import Vision
import AppKit
import CoreML
import ImageIO
import MetalKit

enum Problem: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

struct Picture {
    let color: MTLTexture
    let depth: MTLTexture
    var aspect: Float { Float(color.width) / Float(color.height) }
}

final class Processor {
    let device: MTLDevice
    init(device: MTLDevice) { self.device = device }

    // ImageIO applies camera orientation while decoding, before both inference and display.
    func load(_ url: URL, sample: Bool = false) throws -> Picture {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 6144]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Problem.message("Couldn’t read this picture. Try a JPEG, HEIC, PNG, TIFF or WebP file.") }
        if sample, let cache = Bundle.main.url(forResource:"Axiom",withExtension:"depth"),
           let data = try? Data(contentsOf:cache), data.count == 518*392*4 {
            let values = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
            return try textures(image,values,518,392)
        }
        return try process(image)
    }

    func process(_ image: CGImage) throws -> Picture {
        // Only image imports need the depth model. Do not pin its weights or inference
        // buffers for the lifetime of a wallpaper.
        guard let url = Bundle.main.url(forResource: "DepthAnythingV2SmallF16", withExtension: "mlmodelc")
        else { throw Problem.message("The depth model is missing. Rebuild Parallax.") }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        let model = try MLModel(contentsOf:url,configuration:config)
        guard let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint
        else { throw Problem.message("Can’t load the depth estimator.") }
        let input = try MLFeatureValue(cgImage: image, constraint: constraint,
            options: [.cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue])
        let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
        guard let pixels = output.featureValue(for: "depth")?.imageBufferValue else {
            throw Problem.message("No depth information was returned.")
        }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        let half = CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_OneComponent16Half
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        let ptr = CVPixelBufferGetBaseAddress(pixels)!
        var values = [Float]()
        values.reserveCapacity(width * height)
        for y in 0..<height {
            let src = ptr + y * stride
            for x in 0..<width {
                let v = half ? Float(src.assumingMemoryBound(to: Float16.self)[x]) : src.assumingMemoryBound(to: Float.self)[x]
                values.append(v.isFinite ? v : 0)
            }
        }
        // Ignore extreme outliers. Flat art gets a gentle curved surface as a fallback.
        let sorted = values.sorted()
        let low = sorted[sorted.count/100], high = sorted[sorted.count*99/100]
        let span = max(high-low, 0.0001)
        let strength = min(1, (high-low) / max(0.001, high*0.13))
        for i in values.indices {
            let x = (Float(i % width)+0.5)/Float(width) - 0.5
            let y = (Float(i / width)+0.5)/Float(height) - 0.5
            let relief = max(0, 0.85 - 2*(x*x+y*y))
            values[i] = min(1,max(0,(values[i]-low)/span))*strength + relief*(1-strength)
        }
        return try textures(image,values,width,height)
    }

    private func textures(_ image:CGImage,_ values:[Float],_ width:Int,_ height:Int) throws -> Picture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: false)
        desc.usage = .shaderRead
        guard let depth = device.makeTexture(descriptor: desc) else { throw Problem.message("Insufficient graphics memory.") }
        values.withUnsafeBytes { p in
            depth.replace(region: MTLRegionMake2D(0,0,width,height), mipmapLevel: 0, withBytes: p.baseAddress!, bytesPerRow: width*4)
        }
        // Draw in sRGB, including monochrome and wide-gamut originals.
        let w = image.width, h = image.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Problem.message("Not enough memory to open this picture.") }
        context.setFillColor(gray: 0.07, alpha: 1)
        context.fill(CGRect(x:0,y:0,width:w,height:h))
        context.draw(image, in: CGRect(x:0,y:0,width:w,height:h))
        let rgba = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        rgba.usage = .shaderRead
        guard let color = device.makeTexture(descriptor: rgba), let queue = device.makeCommandQueue(),
              let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder()
        else { throw Problem.message("Insufficient graphics memory.") }
        color.replace(region: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: w*4)
        blit.generateMipmaps(for: color)
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        return Picture(color: color, depth: depth)
    }
}
