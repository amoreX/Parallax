import AppKit
import SwiftUI
import MetalKit

final class CinemaWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class Screen: MTKView, MTKViewDelegate {
    unowned let app: Studio
    var layout: Framing?
    var bar: NSView?
    private(set) var previous: Controls?
    private var framing: Framing?
    private var revision = -1
    private var unchanged = 0
    init(_ app: Studio, size: NSSize, layout: Framing? = nil, withControls: Bool = true) {
        self.app = app
        self.layout = layout
        super.init(frame:NSRect(origin:.zero,size:size),device:app.renderer.device)
        colorPixelFormat = .bgra8Unorm
        // Depth is cleared and discarded in the same render pass. Keep it in
        // tile memory rather than allocating a display-sized backing texture.
        if app.renderer.device.supportsFamily(.apple1) { depthStencilStorageMode = .memoryless }
        depthStencilPixelFormat = .depth32Float
        (layer as? CAMetalLayer)?.maximumDrawableCount = 2
        preferredFramesPerSecond = 60
        delegate = self
        registerForDraggedTypes([.fileURL,.png,.tiff])
        if withControls {
            let tools = NSHostingView(rootView:Bar(app:app))
            bar = tools
            let status = NSHostingView(rootView:Status(app:app))
            for item in [tools as NSView, status as NSView] {
                item.translatesAutoresizingMaskIntoConstraints = false
                addSubview(item)
                item.centerXAnchor.constraint(equalTo:centerXAnchor).isActive = true
            }
            tools.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-4).isActive = true
            status.topAnchor.constraint(equalTo:safeAreaLayoutGuide.topAnchor,constant:14).isActive = true
        }
    }
    required init(coder:NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func draggingEntered(_ sender:NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender:NSDraggingInfo) -> Bool { app.receive(sender.draggingPasteboard) }
    override func mouseDown(with event:NSEvent) {
        if event.clickCount == 2 { app.fullscreen() }
        else if !app.presenting { window?.performDrag(with:event) }
        else { app.reveal() }
    }
    var exposed: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && app.isUncovered(window)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name:NSWindow.didChangeOcclusionStateNotification, object:nil)
        guard let window else { isPaused = true; return }
        NotificationCenter.default.addObserver(self,selector:#selector(visibilityChanged),
            name:NSWindow.didChangeOcclusionStateNotification,object:window)
        // Ordering a window can finish after AppKit attaches its view.
        DispatchQueue.main.async { [weak self] in self?.visibilityChanged() }
    }

    @objc private func visibilityChanged() {
        guard window != nil else { return }
        if !exposed {
            isPaused = true
            previous = nil
            releaseDrawables()
        }
        app.visibilityChanged()
    }

    func wake() {
        guard exposed else { return }
        unchanged = 0
        if isPaused { isPaused = false }
    }

    func mtkView(_ view: MTKView,drawableSizeWillChange size:CGSize) {
        previous = nil
        wake()
    }
    func draw(in view: MTKView) {
        guard exposed, bounds.height > 0 else { previous = nil; return }
        var frame = layout ?? Framing(aspect:Float(bounds.width/bounds.height))
        frame.fit = app.fit
        let params = app.controls()
        guard params != previous || framing != frame || revision != app.renderer.revision else {
            unchanged += 1
            if unchanged >= 6 && !app.waitingToHideBar {
                isPaused = true
                app.screenSettled()
            }
            return
        }
        unchanged = 0
        guard let drawable = currentDrawable, let z = depthStencilTexture else { return }
        if app.renderer.render(drawable.texture,z:z,frame:frame,controls:params,drawable:drawable) != nil {
            previous = params
            framing = frame
            revision = app.renderer.revision
        }
    }
}

enum Wall {
    // Use millimetres on a pair of displays, since a scaled Retina point on
    // the laptop can be a different physical size from the desktop monitor.
    static func rects(_ screens:[NSScreen]) -> [CGRect] {
        guard screens.count == 2 else { return screens.map(\.frame) }
        let sizes = screens.map { screen -> CGSize in
            guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return .zero }
            return CGDisplayScreenSize(CGDirectDisplayID(n.uint32Value))
        }
        guard sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return screens.map(\.frame) }
        let a = screens[0].frame, b = screens[1].frame
        let one = CGRect(origin:.zero,size:sizes[0])
        var two = CGRect(origin:.zero,size:sizes[1])
        if b.maxY <= a.minY || b.minY >= a.maxY {
            two.origin.x = (one.width-two.width)/2
            two.origin.y = b.midY > a.midY ? one.height : -two.height
        } else {
            two.origin.x = b.midX > a.midX ? one.width : -two.width
            two.origin.y = (one.height-two.height)/2
        }
        return [one,two]
    }
    static func slices(_ rects:[CGRect]) -> [Framing] {
        let wall = rects.reduce(CGRect.null){ $0.union($1) }
        return rects.map { rect in
            let region = SIMD4<Float>(Float((rect.minX-wall.minX)/wall.width),Float((wall.maxY-rect.maxY)/wall.height),
                Float(rect.width/wall.width),Float(rect.height/wall.height))
            return Framing(region:region,aspect:Float(wall.width/wall.height))
        }
    }
}
