import simd
import ServiceManagement
import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class Studio: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, ObservableObject {
    @Published private(set) var cameraOn = false { didSet { sceneChanged() } }
    @Published private(set) var faceFound = false
    @Published var reverse = false { didSet { sceneChanged() } }
    private let tracker: FaceTracking
    private var faceLock = FaceLock()
    private var pose = HeadPose()
    private var head = SIMD3<Float>.zero
    private var lastFace = 0.0
    private let store: SceneStore
    private var currentName: String?
    private var currentImage: UUID?
    private var saveTask: DispatchWorkItem?
    private var savingEnabled = false
    @Published private(set) var openAtLogin = false
    init(tracker: FaceTracking = Tracker(), store:SceneStore = .standard) {
        self.tracker = tracker
        self.store = store
    }

    @Published var gain = 0.80 { didSet { sceneChanged() } }
    @Published var prism = 0.85 { didSet { sceneChanged() } }
    @Published var paused = false {
        didSet {
            guard oldValue != paused else { return }
            updateCapture()
            sceneChanged()
        }
    }
    @Published var busy = false
    @Published var presenting = false
    @Published private(set) var wallpaperOn = false { didSet { sceneChanged() } }
    private let wallpaper = Wallpaper()
    @Published var screenCount = 1
    @Published var fit = false { didSet { sceneChanged() } }
    var panelOpen = false
    var renderer: Renderer!
    private var processor: Processor!
    private var primary: NSWindow!
    private var wallpaperSheet: NSPanel?
    private var cinema: [NSWindow] = []
    private var savedOptions: NSApplication.PresentationOptions = []
    private var area = CGRect.zero
    private var lastShown = 0.0
    private var lastUpdate = 0.0
    private var motion = ViewMotion()
    private var poseFilter = PoseFilter()
    var isUncovered: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }
    var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    private var request = 0
    private let worker = DispatchQueue(label:"parallax.images",qos:.userInitiated)
    private var firstFile: URL?
    private var lastPointer = CGPoint.zero
    private var idleTimer: Timer?
    private var visibilityTask: DispatchWorkItem?
    private var screensAsleep = false
    private var capturing = false
    private var views: [Screen] {
        var result = wallpaper.screens + cinema.compactMap { $0.contentView as? Screen }
        if let editor = primary?.contentView as? Screen { result.append(editor) }
        return result
    }

    var waitingToHideBar: Bool {
        presenting && !panelOpen && CACurrentMediaTime()-lastShown < 2.4 &&
        (cinema.first?.contentView as? Screen)?.bar?.isHidden == false
    }

    private func wakeScreens() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard !screensAsleep else { return }
        for screen in views { screen.wake() }
    }

    // A single inexpensive cursor check replaces a display link per monitor.
    // Camera samples wake the display links directly. The slow timer only
    // checks for a lost viewer when head tracking is stationary.
    func screenSettled() {
        guard idleTimer == nil, !paused, !screensAsleep else { return }
        let visible = views.filter(\.exposed)
        guard !visible.isEmpty, visible.allSatisfy(\.isPaused) else { return }
        if cameraOn && !faceFound { return }
        let origin = lastPointer
        let timer = Timer(timeInterval:cameraOn ? 0.1 : 1.0/30, repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let changed = self.cameraOn ? CACurrentMediaTime()-self.lastFace >= FaceLock.timeout
                                        : self.pointerLocation() != origin
            if changed { self.wakeScreens() }
        }
        RunLoop.main.add(timer,forMode:.common)
        idleTimer = timer
    }

    func visibilityChanged() {
        visibilityTask?.cancel()
        // A short grace period avoids cycling the camera between the editor,
        // desktop and presentation windows during a transition.
        if views.contains(where: \.exposed) {
            wakeScreens()
            updateCapture()
        } else {
            idleTimer?.invalidate()
            idleTimer = nil
            let task = DispatchWorkItem { [weak self] in self?.updateCapture() }
            visibilityTask = task
            DispatchQueue.main.asyncAfter(deadline:.now()+1,execute:task)
        }
    }

    @objc private func displaysSlept() {
        screensAsleep = true
        for screen in views { screen.isPaused = true }
        idleTimer?.invalidate()
        idleTimer = nil
        updateCapture()
    }
    @objc private func displaysWoke() {
        screensAsleep = false
        wakeScreens()
        updateCapture()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            guard let gpu = MTLCreateSystemDefaultDevice() else { throw Problem.message("This app needs a Metal GPU.") }
            renderer = try Renderer(device:gpu)
            processor = Processor(device:gpu)
        } catch { NSAlert(error:error).runModal(); NSApp.terminate(nil); return }
        screenCount = NSScreen.screens.count
        refreshLogin()
        let saved = try? store.read()
        menus()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self,selector:#selector(displaysSlept),name:NSWorkspace.screensDidSleepNotification,object:nil)
        workspace.addObserver(self,selector:#selector(displaysWoke),name:NSWorkspace.screensDidWakeNotification,object:nil)
        let usable = NSScreen.main?.visibleFrame.size ?? NSSize(width:1200,height:800)
        let w = min(1280,usable.width*0.91,usable.height*1.35)
        let size = NSSize(width:w,height:w/1.5)
        primary = NSWindow(contentRect:NSRect(origin:.zero,size:size),
            styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        primary.titlebarAppearsTransparent = true
        primary.titleVisibility = .hidden
        primary.title = "Parallax"
        primary.isReleasedWhenClosed = false
        primary.backgroundColor = .black
        primary.minSize = NSSize(width:740,height:360)
        if firstFile != nil || saved?.wallpaper != true { primary.contentView = Screen(self,size:size) }
        primary.delegate = self
        primary.standardWindowButton(.zoomButton)?.target = self
        primary.standardWindowButton(.zoomButton)?.action = #selector(toggleView)
        primary.center()
        if store.folder == SceneStore.standard.folder { primary.setFrameAutosaveName("Parallax editor") }
        if firstFile != nil || saved?.wallpaper != true {
            primary.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
        }
        NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.mouseMoved,.leftMouseDragged]) { [weak self] event in
            guard let self, NSApp.modalWindow == nil, self.wallpaperSheet == nil, NSApp.keyWindow?.attachedSheet == nil else { return event }
            if event.type != .keyDown {
                if self.presenting { self.reveal() }
                return event
            }
            if event.modifierFlags.intersection([.command,.option,.control]) != [] || self.panelOpen { return event }
            switch event.keyCode {
            case 53: if self.presenting { self.fullscreen() } else { return event }
            case 49: self.paused.toggle()
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "f": self.fullscreen()
                case "r" where self.cameraOn: self.recenter()
                default: return event
                }
            }
            return nil
        }
        if let firstFile { open(firstFile) }
        else if let saved { restore(saved) }
        else { sample() }
    }

    func application(_ sender:NSApplication, open urls:[URL]) {
        guard let url = urls.first else { return }
        if renderer == nil { firstFile = url } else { showEditor(); open(url) }
    }
    func applicationDidChangeScreenParameters(_ notification:Notification) {
        let count = NSScreen.screens.count
        if presenting && count != screenCount { fullscreen() }
        screenCount = count
        if wallpaperOn { wallpaper.rebuild(self) }
    }
    func applicationWillTerminate(_ notification:Notification) {
        idleTimer?.invalidate()
        visibilityTask?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        saveTask?.cancel()
        saveNow()
        tracker.stop()
    }
    func applicationDidBecomeActive(_ notification:Notification) { refreshLogin() }
    func refreshLogin() {
        guard store.folder == SceneStore.standard.folder else { return }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
    func setOpenAtLogin(_ on:Bool) {
        let service = SMAppService.mainApp
        do {
            if on {
                if service.status == .notRegistered || service.status == .notFound { try service.register() }
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else { try service.unregister() }
        } catch { warn("Couldn’t update Open at Login",error.localizedDescription) }
        refreshLogin()
    }
    func applicationDidHide(_ notification:Notification) { if cameraOn && !wallpaperOn { usePointer() } }
    func windowDidMiniaturize(_ notification:Notification) { if cameraOn && !wallpaperOn { usePointer() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { !wallpaperOn }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if wallpaperOn && sender === primary {
            closeEditor()
            return false
        }
        return true
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showEditor()
        return false
    }

    private func menus() {
        let menu = NSMenu()
        func group(_ name:String) -> NSMenu {
            let item = NSMenuItem()
            menu.addItem(item)
            let sub = NSMenu(title:name)
            item.submenu = sub
            return sub
        }
        let appMenu = group("Parallax")
        appMenu.addItem(withTitle:"About Parallax",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Hide Parallax",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"Quit Parallax",action:#selector(quitEditor),keyEquivalent:"q").target = self
        appMenu.addItem(withTitle:"Quit Parallax Completely",action:#selector(quitCompletely),keyEquivalent:"").target = self
        let file = group("File")
        file.addItem(withTitle:"Open Picture…",action:#selector(choose),keyEquivalent:"o").target = self
        file.addItem(withTitle:"Paste Picture",action:#selector(pastePicture),keyEquivalent:"v").target = self
        file.addItem(withTitle:"Load Sample",action:#selector(sample),keyEquivalent:"").target = self
        file.addItem(.separator())
        file.addItem(withTitle:"Close",action:#selector(closeScene),keyEquivalent:"w").target = self
        let view = group("View")
        view.addItem(withTitle:"Toggle Full Screen",action:#selector(toggleView),keyEquivalent:"f").target = self
        view.addItem(withTitle:"Span Displays",action:#selector(spanDisplays),keyEquivalent:"d").target = self
        view.addItem(.separator())
        view.addItem(withTitle:"Pointer",action:#selector(usePointer),keyEquivalent:"").target = self
        view.addItem(withTitle:"Camera",action:#selector(useCamera),keyEquivalent:"").target = self
        view.addItem(withTitle:"Recenter Camera",action:#selector(recenter),keyEquivalent:"r").target = self
        view.addItem(.separator())
        view.addItem(withTitle:"Set Live Wallpaper…",action:#selector(chooseWallpaper),keyEquivalent:"l").target = self
        view.addItem(withTitle:"Stop Live Wallpaper",action:#selector(stopWallpaper),keyEquivalent:"").target = self
        NSApp.mainMenu = menu
    }
    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        switch item.action {
        case #selector(usePointer): item.state = cameraOn ? .off : .on
        case #selector(useCamera): item.state = cameraOn ? .on : .off
        case #selector(recenter): return cameraOn
        case #selector(chooseWallpaper):
            item.title = wallpaperOn ? "Edit Live Wallpaper…" : "Set Live Wallpaper…"
            return !busy && renderer.revision > 0 && wallpaperSheet == nil
        case #selector(stopWallpaper): return wallpaperOn && wallpaperSheet == nil
        case #selector(quitEditor):
            item.title = wallpaperOn ? "Close Editor and Keep Wallpaper" : "Quit Parallax"
        case #selector(quitCompletely): return wallpaperOn
        case #selector(pauseWallpaper):
            item.title = paused ? "Resume Motion" : "Pause Motion"
        default: break
        }
        return true
    }
    @objc func recenter() {
        pose = HeadPose()
        poseFilter = PoseFilter()
        faceFound = false
        head = .zero
        lastFace = 0
        wakeScreens()
    }
    @objc func usePointer() {
        cameraOn = false
        paused = false
        updateCapture()
        recenter()
    }
    @objc func useCamera() {
        cameraOn = true
        paused = false
        updateCapture()
    }
    private func updateCapture() {
        let needed = cameraOn && !paused && !screensAsleep && views.contains(where: \.exposed)
        guard needed != capturing else { return }
        capturing = needed
        if !needed {
            tracker.stop()
            faceFound = false
            return
        }
        faceLock = FaceLock()
        recenter()
        tracker.start { [weak self] result in
            guard let self, self.capturing else { return }
            switch result {
            case .success(let faces):
                let now = CACurrentMediaTime()
                guard let rect = self.faceLock.select(faces, at: now) else { return }
                if now - self.lastFace >= FaceLock.timeout { self.recenter() }
                self.lastFace = now
                let updated = self.poseFilter.sample(self.pose.sample(rect),at:self.lastFace)
                if !self.faceFound || updated != self.head {
                    self.head = updated
                    self.wakeScreens()
                }
                if !self.faceFound { self.faceFound = true }
            case .failure(let error):
                self.usePointer()
                self.warn("Camera unavailable",error.localizedDescription)
            }
        }
    }
    @objc func quitCompletely() { NSApp.terminate(nil) }
    @objc func quitEditor() {
        if wallpaperOn { closeEditor() } else { quitCompletely() }
    }
    private func closeEditor() {
        guard wallpaperOn else { return }
        if let sheet = wallpaperSheet { sheet.sheetParent?.endSheet(sheet) }
        if presenting { fullscreen() }
        saveNow()
        primary.orderOut(nil)
        primary.contentView = nil
        visibilityChanged()
        if store.folder == SceneStore.standard.folder {
            NSApp.setActivationPolicy(.accessory)
        }
    }
    @objc func showEditor() {
        if store.folder == SceneStore.standard.folder && NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        if !(primary.contentView is Screen) {
            primary.contentView = Screen(self,size:primary.contentLayoutRect.size)
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps:true)
        if primary.isMiniaturized { primary.deminiaturize(nil) }
        (cinema.first ?? primary).makeKeyAndOrderFront(nil)
    }
    @objc func pauseWallpaper() { paused.toggle() }
    @objc func chooseWallpaper() {
        guard !busy, renderer.revision > 0, wallpaperSheet == nil else { return }
        let parent = cinema.first ?? primary!
        if !parent.isVisible { showEditor() }
        var decision = WallpaperChoice.Decision.cancel
        let choice = WallpaperChoice(camera:cameraOn,active:wallpaperOn) { [weak self] result in
            guard let sheet = self?.wallpaperSheet else { return }
            decision = result
            sheet.sheetParent?.endSheet(sheet)
        }
        let sheet = NSPanel(contentViewController:NSHostingController(rootView:choice))
        sheet.styleMask = [.titled]
        sheet.titlebarAppearsTransparent = true
        sheet.titleVisibility = .hidden
        sheet.isReleasedWhenClosed = false
        sheet.hidesOnDeactivate = false
        wallpaperSheet = sheet
        parent.beginSheet(sheet) { [weak self] _ in
            guard let self else { return }
            self.wallpaperSheet = nil
            self.finishWallpaperChoice(decision)
        }
    }
    func finishWallpaperChoice(_ choice:WallpaperChoice.Decision) {
        switch choice {
        case .cancel: return
        case .stop: stopWallpaper()
        case .apply(let camera):
            guard !busy, renderer.revision > 0 else { return }
            let span = presenting ? cinema.count > 1 : wallpaperOn && wallpaper.span
            if presenting { fullscreen() }
            if camera != cameraOn {
                if camera { useCamera() } else { usePointer() }
            }
            if !wallpaperOn {
                wallpaperOn = true
                fit = false
                wallpaper.start(self,span:span)
            } else if wallpaper.span != span {
                wallpaper.span = span
                wallpaper.rebuild(self)
            }
            closeEditor()
        }
    }
    @objc func stopWallpaper() {
        guard wallpaperOn else { return }
        wallpaperOn = false
        wallpaper.stop()
        if cameraOn { usePointer() }
        saveNow()
        showEditor()
    }
    @objc func closeScene() { if presenting { fullscreen() } else { primary.performClose(nil) } }
    @objc func toggleView() { fullscreen() }
    @objc func spanDisplays() { fullscreen(span:true) }
    @objc func choose() {
        showEditor()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        panel.beginSheetModal(for:cinema.first ?? primary) { [weak self] response in
            if response == .OK, let url = panel.url { self?.open(url) }
        }
    }
    @objc func sample() { open(Bundle.main.url(forResource:"Axiom",withExtension:"png")!,demo:true) }
    @objc func pastePicture() { if !receive(.general) { NSSound.beep() } }
    func receive(_ board:NSPasteboard) -> Bool {
        if let url = (board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL])?.first {
            open(url)
            return true
        }
        guard let img = NSImage(pasteboard:board),
              let cg = img.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return false }
        let id = UUID()
        load(name:"Clipboard",image:id) { [store] processor in
            try store.stage(id,from:cg)
            return try processor.load(store.photo(id))
        }
        return true
    }
    func open(_ url:URL,demo:Bool = false) {
        let id = demo ? nil : UUID()
        load(name:url.lastPathComponent,image:id) { [store] processor in
            guard let id else { return try processor.load(url,sample:true) }
            try store.stage(id,from:url)
            return try processor.load(store.photo(id))
        }
    }
    private func restore(_ saved:Session) {
        let url = saved.image.map(store.photo) ?? Bundle.main.url(forResource:"Axiom",withExtension:"png")!
        load(name:saved.name,image:saved.image,restoring:saved) {
            try $0.load(url,sample:saved.image == nil)
        }
    }
    private func sceneChanged() {
        wakeScreens()
        guard savingEnabled else { return }
        saveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveTask = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15,execute:task)
    }
    private func saveNow() {
        guard savingEnabled, let name = currentName else { return }
        let session = Session(image:currentImage,name:name,gain:gain,prism:prism,fit:fit,
            camera:cameraOn,reverse:reverse,paused:paused,position:paused ? motion.position : .zero,
            wallpaper:wallpaperOn,span:wallpaperOn && wallpaper.span)
        do { try store.write(session) }
        catch { warn("Couldn’t save the scene",error.localizedDescription) }
    }
    private func load(name:String,image:UUID?,restoring saved:Session? = nil,
                      operation:@escaping(Processor)throws->Picture) {
        request += 1
        let id = request
        busy = true
        worker.async {
            let result = autoreleasepool { Result { try operation(self.processor) } }
            DispatchQueue.main.async {
                guard self.request == id else {
                    if saved == nil, let image { self.store.discard(image) }
                    return
                }
                self.busy = false
                do {
                    let picture = try result.get()
                    try self.renderer.setPicture(picture)
                    self.savingEnabled = false
                    self.currentImage = image
                    self.currentName = name
                    self.primary.title = "Parallax — " + name
                    if let saved {
                        self.gain = saved.gain
                        self.prism = saved.prism
                        self.fit = saved.fit
                        self.reverse = saved.reverse
                        self.motion.position = saved.position
                        if saved.wallpaper {
                            self.wallpaperOn = true
                            self.wallpaper.start(self,span:saved.span)
                            if !self.primary.isVisible && self.store.folder == SceneStore.standard.folder {
                                NSApp.setActivationPolicy(.accessory)
                            }
                        }
                        self.paused = saved.paused
                        self.cameraOn = saved.camera
                        self.updateCapture()
                    } else {
                        self.prism = image == nil ? 0.85 : 0
                        if !self.wallpaperOn { self.fit = image != nil }
                        self.paused = false
                    }
                    self.wakeScreens()
                    self.savingEnabled = true
                    self.saveNow()
                } catch {
                    if saved == nil, let image { self.store.discard(image) }
                    self.warn("Couldn’t open picture",error.localizedDescription)
                }
            }
        }
    }
    private func warn(_ title:String,_ detail:String) {
        showEditor()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for:cinema.first ?? primary)
    }
    func reveal() {
        if !waitingToHideBar { wakeScreens() }
        lastShown = CACurrentMediaTime()
        if let bar = (cinema.first?.contentView as? Screen)?.bar, bar.isHidden { bar.isHidden = false }
    }
    func fullscreen(span:Bool = false) {
        if presenting {
            presenting = false
            NSApp.presentationOptions = savedOptions
            primary.makeKeyAndOrderFront(nil)
            for win in cinema { win.orderOut(nil); win.contentView = nil; win.close() }
            cinema.removeAll()
            if !span { return }
        }
        guard let first = primary.screen ?? NSScreen.main else { return }
        if span && NSScreen.screens.count < 2 {
            warn("One display connected","Connect a second display in extended mode to span screens.")
            return
        }
        let screens = span ? [first]+NSScreen.screens.filter { $0 != first } : [first]
        let frames = Wall.slices(Wall.rects(screens))
        area = screens.reduce(CGRect.null) { $0.union($1.frame) }
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.autoHideDock,.autoHideMenuBar]
        presenting = true
        for (index,screen) in screens.enumerated() {
            let win = CinemaWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
            win.isReleasedWhenClosed = false
            win.level = .normal
            win.backgroundColor = .black
            win.acceptsMouseMovedEvents = true
            win.contentView = Screen(self,size:screen.frame.size,layout:frames[index],withControls:index == 0)
            win.setFrame(screen.frame,display:true)
            win.orderFront(nil)
            cinema.append(win)
        }
        primary.orderOut(nil)
        cinema.first?.makeKeyAndOrderFront(nil)
        reveal()
    }
    static func pointerTarget(_ point:CGPoint,in frame:CGRect) -> SIMD3<Float> {
        guard frame.width > 0 && frame.height > 0 else { return .zero }
        return .init(Float(min(1,max(-1,2*(point.x-frame.midX)/frame.width))),
                     Float(min(1,max(-1,2*(frame.midY-point.y)/frame.height))),0)
    }
    func controls() -> Controls {
        let now = CACurrentMediaTime()
        let dt = Float(min(0.05,now-lastUpdate))
        if dt > 0.002 {
            lastUpdate = now
            if presenting && now-lastShown > 2.3 && !panelOpen,
               let bar = (cinema.first?.contentView as? Screen)?.bar, !bar.isHidden,
               !bar.bounds.contains(bar.convert(bar.window!.mouseLocationOutsideOfEventStream,from:nil)) {
                bar.isHidden = true
                NSCursor.setHiddenUntilMouseMoves(true)
            }
            if !paused {
                let target: SIMD3<Float>
                if cameraOn {
                    if faceFound && now-lastFace >= FaceLock.timeout {
                        faceFound = false
                        poseFilter = PoseFilter()
                    }
                    target = faceFound ? head * SIMD3<Float>(reverse ? -1 : 1,1,1) : .zero
                } else {
                    let p = pointerLocation()
                    lastPointer = p
                    var frame = presenting ? area : primary.frame
                    if wallpaperOn && !presenting {
                        frame = wallpaper.span ? wallpaper.area :
                            (NSScreen.screens.first { $0.frame.contains(p) }?.frame ?? primary.frame)
                    }
                    target = Self.pointerTarget(p,in:frame)
                }
                motion.update(target:target,camera:cameraOn,dt:dt)
            }
        }
        return Controls(eye:motion.position,depth:Float(gain),prism:Float(prism))
    }
}
