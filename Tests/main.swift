import simd
import AppKit
import Metal

let device = MTLCreateSystemDefaultDevice()!
let renderer = try Renderer(device:device)
let processor = Processor(device:device)
let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
let image = try processor.load(Bundle.main.url(forResource:"Axiom",withExtension:"png")!)
var depth = [Float](repeating:0,count:image.depth.width * image.depth.height)
image.depth.getBytes(&depth,bytesPerRow:image.depth.width*4,from:MTLRegionMake2D(0,0,image.depth.width,image.depth.height),mipmapLevel:0)
try depth.withUnsafeBytes { try Data($0).write(to:root.appendingPathComponent("Axiom.depth")) }
try renderer.setPicture(image)
let w = 1200, h = 800
let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
desc.usage = .renderTarget
let target = device.makeTexture(descriptor:desc)!
desc.pixelFormat = .depth32Float
let z = device.makeTexture(descriptor:desc)!
func frame(_ name:String,_ x:Float, y:Float=0, lean:Float=0, gain:Float=0.8, prism:Float=0, layout:Framing=Framing()) throws -> Data {
    let cmd = renderer.render(target,z:z,frame:layout,controls:Controls(eye:.init(x,y,lean),depth:gain,prism:prism))!
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    target.getBytes(context.data!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
    let data = NSBitmapImageRep(cgImage:context.makeImage()!).representation(using:.png,properties:[:])!
    try data.write(to:root.appendingPathComponent(name+".png"))
    print(name,data.count,"bytes · GPU",Int(1000000*(cmd.gpuEndTime-cmd.gpuStartTime)),"µs")
    return data
}
let zero = try frame("center",0)
let right = try frame("right",1)
let left = try frame("left",-0.85,y:0.3,prism:0.85)
let flat = try frame("flat",1,gain:0)
precondition(flat == zero && zero != right && left != right && zero.count > 100000)
let _ = try frame("diagonal",-1,y:1,lean:0.6,prism:0.85)

func checkFaceLock() {
    func box(_ x: CGFloat, width: CGFloat = 0.18) -> CGRect {
        CGRect(x:x-width/2,y:0.35,width:width,height:width*1.3)
    }
    var lock = FaceLock()
    let first = box(0.35), other = box(0.72,width:0.28)
    precondition(lock.select([],at:0) == nil)
    precondition(lock.select([first],at:0) == first)
    for i in 1...60 {
        let viewer = box(0.35+CGFloat(i)/500)
        let faces = i.isMultiple(of:2) ? [viewer,other] : [other,viewer]
        precondition(lock.select(faces,at:Double(i)/30) == viewer, "Larger bystander stole focus")
    }
    precondition(lock.select([other],at:2.8) == nil)
    precondition(lock.select([other,box(0.45)],at:3) == box(0.45))
    precondition(lock.select([],at:3.7) == nil)
    precondition(lock.select([other],at:4.1) == nil)
    precondition(lock.select([other],at:4.3) == other, "Should reacquire after sustained loss")

    lock = FaceLock()
    let neighbor = box(0.41,width:0.17)
    precondition(lock.select([neighbor,first],at:0) == first)
    precondition(lock.select([neighbor],at:0.05) == nil)
    precondition(lock.select([first,neighbor],at:0.1) == first)

    // Similar-sized faces move through one another in opposite directions.
    lock = FaceLock()
    for i in 0...20 {
        let a = box(0.30+CGFloat(i)*0.02)
        let b = box(0.71-CGFloat(i)*0.02)
        let faces = i == 0 ? [a] : [b,a]
        precondition(lock.select(faces,at:Double(i)/30) == a, "Lost viewer at crossing")
    }
    print("Multi-face lock, changing detection order, crossings, dropout and reacquisition passed")
}
checkFaceLock()

func checkCadence() {
    var cadence = DetectionCadence()
    var idle = 0, still = 0
    for i in 0..<120 {
        let now = Double(i)/30
        if cadence.check(at:now,brightness:{ _,_ in UInt8(104+i%3) }) {
            if i >= 30 && i < 60 { idle += 1 }
            if i >= 90 { still += 1 }
            cadence.detected(i >= 60,at:now)
        }
    }
    precondition((4...6).contains(idle) && (9...11).contains(still))
    for i in 120..<132 {
        precondition(cadence.check(at:Double(i)/30) { x,y in x < 5 && y < 6 ? 150 : 104 },
                     "Vision should wake immediately and stay active during motion")
    }
    print("Vision checks per second at rest: no face",idle,"still viewer",still,"and immediate motion wake")
}
checkCadence()

// Time from the first changed 30 Hz pose sample to half travel in the
// rendered controls. Camera hardware and GPU presentation are excluded.
func response(_ distance: Float, refresh: Int = 60) -> Int {
    var filter = PoseFilter()
    var motion = ViewMotion()
    var target = SIMD3<Float>.zero
    for i in -refresh..<refresh {
        if i % (refresh / 30) == 0 {
            target = filter.sample(.init(i < 0 ? 0 : distance,0,0),at:Double(i)/Double(refresh))
        }
        motion.update(target:target,camera:true,dt:1/Float(refresh))
        if motion.position.x >= distance * 0.5 { return Int((1000.0 * Double(i+1) / Double(refresh)).rounded()) }
    }
    return 1000
}
for fps in [30,60,120] {
    let small = response(0.12,refresh:fps)
    let large = response(0.6,refresh:fps)
    precondition(small <= 80 && large <= 110, "Camera motion is lagging")
    print("Half travel at \(fps) Hz, small step \(small) ms, large step \(large) ms")
}

func checkStability() {
    var head = PoseFilter()
    for i in 0..<90 {
        let tiny = SIMD3<Float>(0.02,-0.025,0.06) * (i%2 == 0 ? Float(1) : -1)
        let sample = head.sample(i == 42 ? .one : tiny,at:Double(i)/30)
        precondition(sample == .zero,"Unexpected motion from small camera jitter")
    }
    for fps in [30,60,120] {
        var filter = PoseFilter()
        var motion = ViewMotion()
        let dt = 1 / Float(fps)
        let step = SIMD3<Float>(0.6,-0.5,0.4)
        var dest = SIMD3<Float>.zero
        for i in 0..<fps*2 {
            if i % (fps/30) == 0 { dest = filter.sample(step,at:Double(i)/Double(fps)) }
            motion.update(target:dest,camera:true,dt:dt)
            precondition(motion.position.x <= step.x)
            if i == fps/4 { precondition(motion.position.x > 0.5,"Excessive camera delay") }
        }
        let still = motion.position
        for i in 0..<fps {
            let n: Float = (i / (fps/30))%2 == 0 ? 1 : -1
            if i % (fps/30) == 0 {
                dest = filter.sample(step+SIMD3<Float>(0.01,0.01,0.025)*n,at:2+Double(i)/Double(fps))
            }
            motion.update(target:dest,camera:true,dt:dt)
        }
        precondition(simd_distance(still,motion.position)<0.006)
        var pointer = ViewMotion()
        for _ in 0..<fps { pointer.update(target:.init(0.003,0.003,0),camera:false,dt:dt) }
        precondition(pointer.position == .zero)
        for _ in 0..<fps { pointer.update(target:.init(1,-1,0),camera:false,dt:dt) }
        precondition(pointer.position == SIMD3<Float>(1,-1,0))
    }
    print("Camera jitter and outlier suppression, step response, pointer stability and full travel passed")
}
checkStability()

let bounds = CGRect(x:100,y:50,width:800,height:600)
precondition(Studio.pointerTarget(CGPoint(x:500,y:350),in:bounds) == .zero)
precondition(Studio.pointerTarget(CGPoint(x:100,y:650),in:bounds) == SIMD3<Float>(-1,-1,0))
precondition(Studio.pointerTarget(CGPoint(x:1200,y:0),in:bounds) == SIMD3<Float>(1,1,0))
let wall = Wall.slices([CGRect(x:0,y:200,width:600,height:340),CGRect(x:140,y:0,width:320,height:200)])
for fit in [true,false] {
    let portions = wall.map { f -> SIMD4<Float> in
        var f = f
        f.fit = fit
        return f.crop(photo:image.aspect)
    }
    let a = portions[0], b = portions[1]
    precondition(abs(a.y+a.w-b.y)<0.00001 && abs(a.x+a.z/2-b.x-b.z/2)<0.00001)
}
print("Pointer mapping, limits and stacked-display crops passed")
if CommandLine.arguments.contains("--preview") {
    let pipe = Pipe()
    let video = Process()
    video.executableURL = URL(fileURLWithPath:"/usr/bin/env")
    video.arguments = ["ffmpeg","-loglevel","error","-y","-f","rawvideo","-pix_fmt","bgra","-s","1200x800","-r","30","-i","-","-c:v","libx264","-threads","4","-pix_fmt","yuv420p","-crf","16","-movflags","+faststart","Preview.mp4"]
    video.standardInput = pipe
    try video.run()
    var pixels = Data(count:w*h*4)
    for i in 0..<240 {
        try autoreleasepool {
            let t = Float(i) * .pi/120
            let controls = Controls(eye:.init(sin(t)*0.85,sin(t*2)*0.25,cos(t)*0.28),depth:0.8,prism:0.85)
            let cmd = renderer.render(target,z:z,frame:Framing(),controls:controls)!
            cmd.waitUntilCompleted()
            if let error = cmd.error { throw error }
            pixels.withUnsafeMutableBytes { ptr in
                target.getBytes(ptr.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
            }
            try pipe.fileHandleForWriting.write(contentsOf:pixels)
        }
    }
    try pipe.fileHandleForWriting.close()
    video.waitUntilExit()
    precondition(video.terminationStatus == 0)
}
for path in ["/Library/User Pictures/Animals/Owl.heic","/System/Library/Desktop Pictures/Sonoma.heic"] where FileManager.default.fileExists(atPath:path) {
    let photo = try processor.load(URL(fileURLWithPath:path))
    try renderer.setPicture(photo)
    let original = try frame(URL(fileURLWithPath:path).lastPathComponent,0,layout:Framing(fit:true))
    let displaced = try frame(URL(fileURLWithPath:path).lastPathComponent+"-side",0.9,layout:Framing(fit:true))
    precondition(original != displaced)
}
do {
    _ = try processor.load(root.appendingPathComponent("Scene.metal"))
    preconditionFailure()
} catch { print("Unsupported file rejected") }

// Three flat layers: blue foreground, a narrow dark middle surface, and
// green background. Moving right reveals the middle layer, not the green one.
func checkLayerSeparation() throws {
    let width = 518, height = 392
    func texture(_ format: MTLPixelFormat) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:width,height:height,mipmapped:false)
        d.usage = .shaderRead
        return device.makeTexture(descriptor:d)!
    }
    let color = texture(.rgba8Unorm), map = texture(.r32Float)
    var pixels = [UInt32](), depths = [Float]()
    for _ in 0..<height {
        for x in 0..<width {
            pixels.append(x < 240 ? 0xffff0000 : x < 286 ? 0xff111111 : 0xff00ff00)
            depths.append(x < 240 ? 0.96 : x < 286 ? 0.34 : 0)
        }
    }
    let region = MTLRegionMake2D(0,0,width,height)
    color.replace(region:region,mipmapLevel:0,withBytes:pixels,bytesPerRow:width*4)
    map.replace(region:region,mipmapLevel:0,withBytes:depths,bytesPerRow:width*4)
    try renderer.setPicture(Picture(color:color,depth:map))
    let cmd = renderer.render(target,z:z,frame:Framing(aspect:Float(width)/Float(height)),
                              controls:Controls(eye:.init(1,0,0),depth:1.35,prism:0))!
    cmd.waitUntilCompleted()
    if let error = cmd.error { throw error }
    var line = [UInt8](repeating:0,count:w*4)
    target.getBytes(&line,bytesPerRow:w*4,from:MTLRegionMake2D(0,h/2,w,1),mipmapLevel:0)
    let green = (w*44/100 ..< w*58/100).map { line[4*$0+1] }.max()!
    precondition(green < 50,"Distant color leaked through the middle layer at full depth")
    let lastBlue = (0..<w).last { line[4*$0] > 180 }!
    precondition(abs(Float(lastBlue)/Float(w) - 0.428) < 0.015, "Foreground travel changed")
    print("Full-depth layer separation and foreground travel passed")
}
try checkLayerSeparation()

final class TestTracker: FaceTracking {
    var deliver: ((Result<[CGRect],Error>) -> Void)?
    func start(_ receive:@escaping (Result<[CGRect],Error>) -> Void) { deliver = receive }
    func stop() { deliver = nil }
}

let sessionFolder = root.appendingPathComponent(UUID().uuidString)
let sessionStore = SceneStore(folder:sessionFolder)
let copied = UUID()
try sessionStore.stage(copied,from:Bundle.main.url(forResource:"Axiom",withExtension:"png")!)
let snapshot = Session(image:copied,name:"Saved picture",gain:1.27,prism:0.33,fit:true,
    camera:true,reverse:true,paused:true,position:.init(0.15,-0.22,0.1),wallpaper:true,span:true)
try sessionStore.write(snapshot)
let savedCopy = try SceneStore(folder:sessionFolder).read()
precondition(savedCopy == snapshot)
let savedImage = try processor.load(sessionStore.photo(copied))
precondition(savedImage.aspect == image.aspect)
print("Saved photo and all settings round-tripped")
if CommandLine.arguments.contains("--restore") {
    let app = NSApplication.shared
    let tracker = TestTracker()
    let studio = Studio(tracker:tracker,store:sessionStore)
    app.setActivationPolicy(.accessory)
    app.delegate = studio
    func checkRestore() {
        if studio.busy { DispatchQueue.main.asyncAfter(deadline:.now()+0.1,execute:checkRestore); return }
        precondition(studio.wallpaperOn && studio.cameraOn && tracker.deliver == nil && studio.paused && studio.reverse)
        precondition(studio.controls().eye == snapshot.position && studio.gain == snapshot.gain)
        precondition(studio.prism == snapshot.prism && studio.fit)
        precondition(app.windows.filter { $0.isVisible && $0.title == "Parallax Live Wallpaper" }.count == NSScreen.screens.count)
        precondition(!app.windows.contains { $0.isVisible && $0.title.contains("Saved picture") })
        let restored = try! sessionStore.read()
        precondition(restored == snapshot)
        print("Restored wallpaper with hidden editor, camera selection, paused viewpoint and display settings")
        studio.usePointer()
        studio.stopWallpaper()
        studio.gain = 0.57
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
            let edit = try! sessionStore.read()!
            precondition(!edit.camera && !edit.wallpaper && !edit.paused && edit.gain == 0.57)
            print("Changes saved after restoring")
            app.terminate(nil)
        }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:checkRestore)
    app.run()
}
try FileManager.default.removeItem(at:sessionFolder)
if CommandLine.arguments.contains("--wallpaper") {
    let app = NSApplication.shared
    let tracker = TestTracker()
    let folder = root.appendingPathComponent(UUID().uuidString)
    let store = SceneStore(folder:folder)
    let studio = Studio(tracker:tracker,store:store)
    // The real desktop may be covered by other windows during this test.
    var uncovered = true
    studio.isUncovered = { _ in uncovered }
    precondition(!studio.cameraOn && tracker.deliver == nil)
    app.setActivationPolicy(.accessory)
    app.delegate = studio
    func desktopWindows() -> [NSWindow] {
        app.windows.filter { $0.title == "Parallax Live Wallpaper" && $0.isVisible }
    }
    func testWallpaper() {
        if studio.busy { DispatchQueue.main.asyncAfter(deadline:.now()+0.1,execute:testWallpaper); return }
        let frame = NSScreen.screens.first!.frame
        var pointer = CGPoint(x:frame.midX,y:frame.midY)
        studio.pointerLocation = { pointer }
        studio.finishWallpaperChoice(.cancel)
        precondition(!studio.wallpaperOn && !studio.cameraOn)
        studio.finishWallpaperChoice(.apply(false))
        let windows = desktopWindows()
        precondition(windows.count == NSScreen.screens.count && studio.wallpaperOn)
        for win in windows {
            precondition((win.contentView as? Screen)?.preferredFramesPerSecond == 60)
            precondition(win.ignoresMouseEvents && !win.canBecomeKey && win.collectionBehavior.contains(.canJoinAllSpaces))
            precondition(win.level.rawValue > CGWindowLevelForKey(.desktopWindow))
            precondition(win.level.rawValue < CGWindowLevelForKey(.desktopIconWindow))
            precondition(win.frame == win.screen?.frame)
        }
        // Give first-use pipeline compilation time to finish. A display change
        // may replace the original window, so inspect the current live view.
        let deadline = CACurrentMediaTime()+12
        func checkMotion(_ step:Int) {
            let eye = (desktopWindows().first?.contentView as? Screen)?.previous?.eye
            if CACurrentMediaTime() >= deadline {
                print("Desktop did not reach the expected pointer position at step",step,eye as Any)
                exit(2)
            }
            var next = step
            if step == 0 && eye == .zero {
                pointer.x = frame.midX + frame.width*0.25
                next = 1
            } else if step == 1 && eye == SIMD3<Float>(0.5,0,0) {
                next = 2
            } else if step == 2 {
                precondition(eye == SIMD3<Float>(0.5,0,0), "Stationary pointer should hold the view")
                precondition((desktopWindows().first?.contentView as? Screen)?.isPaused == true)
                print("Desktop follows pointer and sleeps at rest")
                studio.showEditor()
                studio.finishWallpaperChoice(.apply(true))
                studio.quitEditor()
                studio.applicationDidHide(Notification(name:NSApplication.didHideNotification))
                studio.windowDidMiniaturize(Notification(name:NSWindow.didMiniaturizeNotification))
                let chosen = try! store.read()!
                precondition(chosen.camera && chosen.wallpaper)
                studio.finishWallpaperChoice(.cancel)
                precondition(studio.cameraOn && tracker.deliver != nil)
                studio.pauseWallpaper()
                precondition(studio.cameraOn && studio.paused && tracker.deliver == nil)
                studio.pauseWallpaper()
                precondition(studio.cameraOn && !studio.paused && tracker.deliver != nil)
                NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.screensDidSleepNotification,object:nil)
                precondition(tracker.deliver == nil)
                NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.screensDidWakeNotification,object:nil)
                precondition(tracker.deliver != nil)
                let center = CGRect(x:0.4,y:0.35,width:0.2,height:0.3)
                let moved = CGRect(x:0.44,y:0.31,width:0.23,height:0.32)
                tracker.deliver?(.success([center]))
                for i in 1...10 {
                    DispatchQueue.main.asyncAfter(deadline:.now()+Double(i)/30) { tracker.deliver?(.success([CGRect(x:0.02,y:0.45,width:0.3,height:0.4), moved])) }
                }
                precondition(studio.faceFound)
                next = 3
            } else if step == 3, let eye, eye.x < 0 && eye.y > 0 && eye.z > 0 {
                uncovered = false
                for win in desktopWindows() {
                    NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:win)
                }
                next = 5
            } else if step == 5 && tracker.deliver == nil {
                precondition(studio.cameraOn)
                uncovered = true
                for win in desktopWindows() {
                    NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification,object:win)
                }
                precondition(tracker.deliver != nil)
                print("Pause, display sleep and occlusion suspend and resume camera capture")
                studio.recenter()
                precondition(!studio.faceFound)
                studio.finishWallpaperChoice(.apply(false))
                let savedPointer = try! store.read()!
                precondition(!savedPointer.camera && savedPointer.wallpaper)
                precondition(!studio.cameraOn && tracker.deliver == nil)
                next = 4
            } else if step == 4 && eye == SIMD3<Float>(0.5,0,0) {
                print("Simulated camera movement, recentering and pointer handoff passed")
                studio.showEditor()
                studio.closeScene()
                precondition(studio.wallpaperOn && !desktopWindows().isEmpty)
                studio.stopWallpaper()
                precondition(desktopWindows().isEmpty && !studio.wallpaperOn)
                print("Desktop geometry, layering, click-through flags, editor close and teardown passed")
                app.terminate(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) { checkMotion(next) }
        }
        checkMotion(0)
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5,execute:testWallpaper)
    app.run()
}
