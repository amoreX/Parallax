import AVFoundation
import Vision
import QuartzCore
import simd

struct HeadPose {
    private var origin: CGRect?
    mutating func sample(_ rect: CGRect) -> SIMD3<Float> {
        // Vision uses unmirrored coordinates with a bottom-left origin.
        guard let ref = origin else { origin = rect; return .zero }
        let x = (ref.midX-rect.midX)/max(0.16,ref.width*1.35)
        let y = (ref.midY-rect.midY)/max(0.16,ref.height)
        let z = log(rect.width/max(0.001,ref.width))*2.2
        return .init(tanh(Float(x)),tanh(Float(y)),tanh(Float(z)))
    }
}

// Only geometry is retained. Start with the largest detection, then predict
// the next position of that face. A missed frame must not switch viewers.
struct FaceLock {
    static let timeout = 1.2
    private var last: CGRect?
    private var seen = 0.0
    private var velocity = CGPoint.zero
    private var others = [CGRect]()

    mutating func select(_ faces: [CGRect], at now: Double) -> CGRect? {
        guard let box = last, now - seen < Self.timeout else {
            guard let first = faces.max(by: { $0.width < $1.width }) else { return nil }
            velocity = .zero
            return accept(first, among: faces, at: now)
        }
        let dt = max(1.0/60, now - seen)
        let lead = min(dt, 0.075)
        let predicted = box.offsetBy(dx: velocity.x * lead, dy: velocity.y * lead)
        // Distances are in face widths/heights, independent of camera resolution.
        func cost(_ rect: CGRect, from reference: CGRect) -> CGFloat {
            let dx = (rect.midX - reference.midX) / reference.width
            let dy = (rect.midY - reference.midY) / reference.height
            let size = log(rect.width / reference.width)
            return dx*dx + dy*dy + 1.6*size*size
        }
        var best: CGRect?
        var limit = pow(min(0.8, 0.32 + 3 * dt), 2)
        for face in faces {
            let score = cost(face, from: predicted)
            guard score < limit else { continue }
            // When the subject disappears, don't adopt a nearby bystander
            // whose detection still matches their own previous position.
            if others.contains(where: { cost(face, from: $0) + 0.015 < score }) { continue }
            best = face
            limit = score
        }
        guard let match = best else { return nil }
        if dt < 0.15 {
            velocity.x += 0.65 * ((match.midX - box.midX) / dt - velocity.x)
            velocity.y += 0.65 * ((match.midY - box.midY) / dt - velocity.y)
        } else {
            velocity = .zero
        }
        return accept(match, among: faces, at: now)
    }

    private mutating func accept(_ face: CGRect, among faces: [CGRect], at now: Double) -> CGRect {
        last = face
        seen = now
        others = faces.filter { $0 != face }
        return face
    }
}

struct PoseFilter {
    private var previous = SIMD3<Float>.zero
    private var filtered = SIMD3<Float>.zero
    private var stable = SIMD3<Float>.zero
    private var time: Double?

    mutating func sample(_ raw: SIMD3<Float>, at now: Double) -> SIMD3<Float> {
        let dt = Float(min(0.1,max(0.001,now - (time ?? now - 1/30))))
        time = now
        let tolerance = SIMD3<Float>(0.029,0.034,0.07)
        for axis in 0..<3 {
            let delta = raw[axis] - filtered[axis]
            // Only sudden large jumps need a second observation. A normal
            // head turn starts moving the view on the first camera frame.
            let jump = max(0.22, 6 * dt)
            if abs(delta) > jump && abs(raw[axis] - previous[axis]) > jump { continue }
            let amount = min(1, abs(delta) / (3 * tolerance[axis]))
            let rate = 5 + 63 * amount * amount
            filtered[axis] += delta * (1-exp(-dt*rate))
            // Box width is noisier than position. Keep its wider still zone
            // near rest, and taper all three zones at full travel.
            let slack = tolerance[axis] * max(0,min(1,(1-abs(filtered[axis]))*4))
            stable[axis] = min(filtered[axis]+slack,max(filtered[axis]-slack,stable[axis]))
        }
        previous = raw
        return stable
    }
}

// Analytic critically damped spring, independent of monitor refresh rate.
struct ViewMotion {
    var position = SIMD3<Float>.zero
    private var velocity = SIMD3<Float>.zero
    private var pointer = SIMD3<Float>.zero

    mutating func update(target:SIMD3<Float>, camera:Bool, dt:Float) {
        var goal = target
        if !camera {
            // Compare to the last accepted point, so slow drags still accumulate.
            for axis in 0..<2 {
                if abs(target[axis]-pointer[axis]) >= 0.006 || abs(target[axis]) == 1 || target[axis] == 0 {
                    pointer[axis] = target[axis]
                }
            }
            goal = pointer
        }
        let frequency: Float = camera ? 54 : 19
        let error = position - goal
        let impulse = velocity + error * frequency
        let decay = exp(-frequency * dt)
        position = goal + (error + impulse * dt) * decay
        velocity = (velocity - impulse * (frequency * dt)) * decay
        if simd_distance_squared(position,goal) < 1e-9 && simd_length_squared(velocity) < 1e-6 {
            velocity = .zero
            position = goal
        }
    }
}

protocol FaceTracking: AnyObject {
    func start(_ receive: @escaping (Result<[CGRect], Error>) -> Void)
    func stop()
}

// Use a sparse brightness comparison to wake Vision on the first changed
// frame. Keep checking periodically even in low light or with a still viewer.
// This state lives on the capture queue and is discarded when capture stops.
struct DetectionCadence {
    private var reference = [UInt8](repeating:0,count:40*30)
    private var activeUntil = 0.0
    private var lastCheck = -Double.infinity
    private var hasFace = false

    mutating func check(_ buffer: CVPixelBuffer, at now: Double) -> Bool {
        // Fall back to full tracking if a camera cannot supply a luma plane.
        guard CVPixelBufferGetPlaneCount(buffer) == 2,
              CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { return true }
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer,0) else { return true }
        let pixels = base.assumingMemoryBound(to:UInt8.self)
        let width = CVPixelBufferGetWidthOfPlane(buffer,0)
        let height = CVPixelBufferGetHeightOfPlane(buffer,0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer,0)
        return check(at:now) { x,y in
            pixels[((2*y+1)*height/60)*stride + (2*x+1)*width/80]
        }
    }

    mutating func check(at now:Double, brightness:(Int,Int)->UInt8) -> Bool {
        var changed = 0
        for y in 0..<30 {
            for x in 0..<40 {
                let i = y*40+x, value = brightness(x,y)
                if abs(Int(value)-Int(reference[i])) > 14 { changed += 1 }
                reference[i] = value
            }
        }
        if changed >= 10 { activeUntil = now + 0.45 }
        guard now < activeUntil || now-lastCheck >= (hasFace ? 0.095 : 0.195) else { return false }
        lastCheck = now
        return true
    }

    mutating func detected(_ found:Bool, at now:Double) {
        if found != hasFace { activeUntil = now + 0.45 }
        hasFace = found
    }
}

final class Tracker: NSObject, FaceTracking, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label:"parallax.camera",qos:.userInitiated)
    private var session: AVCaptureSession?
    private var request: VNDetectFaceRectanglesRequest?
    private var cadence = DetectionCadence()
    private var deliver: ((Result<[CGRect],Error>) -> Void)?
    private var generation = 0

    func start(_ receive: @escaping (Result<[CGRect],Error>) -> Void) {
        generation += 1
        let ticket = generation
        AVCaptureDevice.requestAccess(for:.video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.generation == ticket else { return }
                guard allowed else {
                    receive(.failure(Problem.message("Allow Parallax in System Settings → Privacy & Security → Camera to use head tracking.")))
                    return
                }
                self.queue.async {
                    self.deliver = { [weak self] result in
                        DispatchQueue.main.async {
                            if self?.generation == ticket { receive(result) }
                        }
                    }
                    do { try self.connect() } catch { self.deliver?(.failure(error)) }
                }
            }
        }
    }

    private func connect() throws {
        guard let device = AVCaptureDevice.default(for:.video) else {
            throw Problem.message("No camera found. Connect a camera and try again.")
        }
        let capture = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device:device)
        guard capture.canAddInput(input) else { throw Problem.message("Camera input unavailable.") }
        capture.addInput(input)
        if capture.canSetSessionPreset(.vga640x480) { capture.sessionPreset = .vga640x480 }
        else if capture.canSetSessionPreset(.medium) { capture.sessionPreset = .medium }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self,queue:queue)
        guard capture.canAddOutput(output) else { throw Problem.message("Camera output unavailable.") }
        capture.addOutput(output)
        let formats = output.availableVideoPixelFormatTypes
        if let native = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                         kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange].first(where:formats.contains) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:native]
        } else {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
        }
        request = VNDetectFaceRectanglesRequest()
        if let connection = output.connection(with:.video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        session = capture
        capture.startRunning()
        if !capture.isRunning { throw Problem.message("The camera couldn’t start. Check if it’s in use.") }
    }

    func stop() {
        generation += 1
        queue.async {
            self.deliver = nil
            self.session?.stopRunning()
            self.session = nil
            self.request = nil
            self.cadence = DetectionCadence()
        }
    }

    func captureOutput(_ output:AVCaptureOutput,didOutput frame:CMSampleBuffer,from connection:AVCaptureConnection) {
        let now = CACurrentMediaTime()
        guard session?.outputs.first === output, let request,
              let buffer = CMSampleBufferGetImageBuffer(frame), cadence.check(buffer,at:now) else { return }
        do { try autoreleasepool { try VNImageRequestHandler(cvPixelBuffer:buffer,orientation:.up).perform([request]) } }
        catch { return }
        let faces = (request.results ?? []).compactMap { observation -> CGRect? in
            guard observation.confidence > 0.45, !observation.boundingBox.isEmpty else { return nil }
            return observation.boundingBox
        }
        cadence.detected(!faces.isEmpty,at:now)
        if !faces.isEmpty { deliver?(.success(faces)) }
    }
}
