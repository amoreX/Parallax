import AppKit
import MetalKit

struct Framing: Equatable {
    var region = SIMD4<Float>(0,0,1,1)
    var aspect: Float = 1.5
    var fit = false
    // Every display sees a different crop of the same physical plane.
    func crop(photo: Float) -> SIMD4<Float> {
        let ratio = aspect / photo
        let w = fit ? max(1, ratio) : min(1,ratio)
        let h = fit ? max(1, 1/ratio) : min(1,1/ratio)
        return .init((1-w)/2+region.x*w,(1-h)/2+region.y*h,region.z*w,region.w*h)
    }
}

struct Controls: Equatable {
    var eye = SIMD3<Float>.zero
    var depth: Float = 0.8
    var prism: Float = 0.85
}

final class Renderer {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let refine: MTLComputePipelineState
    let depthState: MTLDepthStencilState
    private(set) var revision = 0
    private var picture: Picture?
    private var background: MTLTexture?
    private let indices: MTLBuffer
    private let columns = 1036, rows = 784
    private let count: Int

    init(device: MTLDevice) throws {
        self.device = device
        guard let queue = device.makeCommandQueue(), let url = Bundle.main.url(forResource:"Scene", withExtension:"metal")
        else { throw Problem.message("Can’t start Metal.") }
        self.queue = queue
        let library = try device.makeLibrary(source: String(contentsOf:url,encoding:.utf8),options:nil)
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name:"surface")
        desc.fragmentFunction = library.makeFunction(name:"shade")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        desc.depthAttachmentPixelFormat = .depth32Float
        pipeline = try device.makeRenderPipelineState(descriptor:desc)
        refine = try device.makeComputePipelineState(function: library.makeFunction(name:"refine")!)
        let z = MTLDepthStencilDescriptor()
        z.depthCompareFunction = .lessEqual
        z.isDepthWriteEnabled = true
        depthState = device.makeDepthStencilState(descriptor:z)!
        var grid = [UInt32]()
        grid.reserveCapacity((columns+2)*2*rows)
        for y in 0..<rows {
            for x in 0...columns {
                let top = UInt32(y*(columns+1)+x)
                grid.append(top)
                grid.append(top+UInt32(columns+1))
            }
            grid.append(UInt32.max) // restart strip
        }
        count = grid.count
        indices = device.makeBuffer(bytes:grid,length:grid.count*4)!
    }

    func setPicture(_ image: Picture) throws {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r16Float,width:columns,height:rows,mipmapped:false)
        desc.usage = [.shaderRead,.shaderWrite]
        let plate = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:columns,height:rows,mipmapped:true)
        plate.usage = [.shaderRead,.shaderWrite]
        guard let background = device.makeTexture(descriptor:plate), let map = device.makeTexture(descriptor:desc), let cmd = queue.makeCommandBuffer(),
              let pass = cmd.makeComputeCommandEncoder() else { throw Problem.message("Can’t allocate the depth surface.") }
        pass.setComputePipelineState(refine)
        pass.setTexture(image.depth,index:0)
        pass.setTexture(image.color,index:1)
        pass.setTexture(map,index:2)
        pass.setTexture(background,index:3)
        pass.dispatchThreads(.init(width:columns,height:rows,depth:1),threadsPerThreadgroup:.init(width:16,height:16,depth:1))
        pass.endEncoding()
        guard let blit = cmd.makeBlitCommandEncoder() else { throw Problem.message("Can’t build background.") }
        blit.generateMipmaps(for:background)
        blit.endEncoding()
        cmd.commit()
        self.background = background
        revision += 1
        picture = Picture(color:image.color,depth:map)
    }

    @discardableResult
    func render(_ target: MTLTexture, z: MTLTexture, frame: Framing, controls: Controls,
                drawable: MTLDrawable? = nil) -> MTLCommandBuffer? {
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = .init(red:0.038,green:0.038,blue:0.047,alpha:1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = z
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        guard let e = cmd.makeRenderCommandEncoder(descriptor:pass) else { return nil }
        if let picture {
            let data = [frame.crop(photo:picture.aspect), SIMD4<Float>(controls.eye,controls.depth),
                        SIMD4<Float>(Float(columns),Float(rows),controls.prism,Float(target.width)/Float(target.height))]
            e.setRenderPipelineState(pipeline)
            e.setDepthStencilState(depthState)
            e.setVertexBytes(data,length:48,index:0)
            e.setFragmentBytes(data,length:48,index:0)
            e.setVertexTexture(picture.depth,index:0)
            e.setFragmentTexture(picture.color,index:0)
            e.setFragmentTexture(picture.depth,index:1)
            e.setFragmentTexture(background,index:2)
            e.drawIndexedPrimitives(type:.triangleStrip,indexCount:count,indexType:.uint32,indexBuffer:indices,indexBufferOffset:0)
        }
        e.endEncoding()
        if let drawable { cmd.present(drawable) }
        cmd.commit()
        return cmd
    }
}
