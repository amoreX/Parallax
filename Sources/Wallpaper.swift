import AppKit

// Keep Finder in charge of clicks and desktop icons. The system wallpaper
// remains in place underneath, including when the app exits unexpectedly.
private final class DesktopWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class Wallpaper {
    private var windows = [NSWindow]()
    private(set) var area = CGRect.zero
    var screens: [Screen] { windows.compactMap { $0.contentView as? Screen } }
    var span = false
    private var item: NSStatusItem?

    func start(_ app: Studio, span: Bool) {
        self.span = span
        rebuild(app)
        let icon = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        icon.button?.image = NSImage(systemSymbolName:"square.3.layers.3d",accessibilityDescription:"Parallax wallpaper")
        icon.button?.toolTip = "Parallax wallpaper"
        let menu = NSMenu()
        func add(_ name:String, _ action:Selector) {
            menu.addItem(withTitle:name,action:action,keyEquivalent:"").target = app
        }
        add("Show Parallax",#selector(Studio.showEditor))
        add("Pause Motion",#selector(Studio.pauseWallpaper))
        menu.addItem(.separator())
        add("Pointer",#selector(Studio.usePointer))
        add("Camera",#selector(Studio.useCamera))
        add("Recenter Camera",#selector(Studio.recenter))
        menu.addItem(.separator())
        add("Stop Live Wallpaper",#selector(Studio.stopWallpaper))
        menu.addItem(withTitle:"Quit Parallax Completely",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"").target = NSApp
        icon.menu = menu
        item = icon
    }

    func rebuild(_ app:Studio) {
        let screens = NSScreen.screens
        let slices = Wall.slices(Wall.rects(screens))
        let previous = windows
        area = screens.reduce(CGRect.null) { $0.union($1.frame) }
        windows = screens.enumerated().map { index, screen in
            let win = DesktopWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
            win.isReleasedWhenClosed = false
            win.title = "Parallax Live Wallpaper"
            win.level = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopWindow))+1)
            win.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
            win.ignoresMouseEvents = true
            win.hasShadow = false
            win.canHide = false
            win.isExcludedFromWindowsMenu = true
            win.isRestorable = false
            win.backgroundColor = .black
            let view = Screen(app,size:screen.frame.size,layout:span ? slices[index] : nil,withControls:false)
            view.unregisterDraggedTypes()
            win.contentView = view
            win.setFrame(screen.frame,display:true)
            win.orderFrontRegardless()
            return win
        }
        discard(previous)
    }

    func stop() {
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
        discard(windows)
        windows.removeAll()
    }

    private func discard(_ windows:[NSWindow]) {
        for win in windows {
            (win.contentView as? Screen)?.isPaused = true
            win.orderOut(nil)
            win.contentView = nil
            win.close()
        }
    }
}
