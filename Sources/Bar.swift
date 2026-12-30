import SwiftUI

private struct Tool: View {
    let symbol: String
    let title: String
    var showName = false
    var active = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action:action) {
            HStack(spacing: 6) {
                Image(systemName:symbol).font(.system(size:14,weight:.medium))
                if showName { Text(title).font(.system(size:13,weight:.medium)) }
            }
            .foregroundStyle(active ? Color.black : .white)
            .padding(.horizontal,showName ? 12 : 8)
            .frame(minWidth:34,minHeight:34)
            .contentShape(Capsule())
            .background(active ? .white : .white.opacity(hover ? 0.15 : 0),in:Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .help(title)
    }
}

struct Bar: View {
    @ObservedObject var app: Studio
    @State private var settings = false
    var divider: some View { Rectangle().fill(.white.opacity(0.22)).frame(width:1,height:20).padding(.horizontal,6) }
    var body: some View {
        HStack(spacing:3) {
            Tool(symbol:"photo.badge.plus",title:"Open",showName:true) { app.choose() }
            divider
            Tool(symbol:"cursorarrow",title:"Pointer",showName:true,active:!app.cameraOn) {
                if app.cameraOn { app.usePointer() } else { app.paused.toggle() }
            }
            .help(app.cameraOn ? "Turn off the camera and follow the pointer" :
                    (app.paused ? "Resume pointer motion" : "Pause pointer motion"))
            Tool(symbol:"video",title:"Camera",showName:true,active:app.cameraOn) {
                app.useCamera()
            }
            .help("Move your head to change the viewpoint. Choose Pointer to turn off the camera.")
            divider
            Image(systemName:"square.3.layers.3d").font(.system(size:15))
            Slider(value:$app.gain,in:0...1.35)
                .controlSize(.small).tint(.white).frame(width:86).padding(.horizontal,6)
                .accessibilityLabel("Depth").help("Depth · \(Int(app.gain*100))%")
            divider
            Tool(symbol:app.wallpaperOn ? "checkmark.circle.fill" : "desktopcomputer",
                 title:"Wallpaper",showName:true,active:app.wallpaperOn) {
                app.chooseWallpaper()
            }
            .disabled(app.busy)
            Tool(symbol:"slider.horizontal.3",title:"Picture and displays",active:settings) { settings.toggle() }
                .popover(isPresented:$settings,arrowEdge:.top) { options }
                .onChange(of:settings) { _, showing in app.panelOpen = showing; app.reveal() }
            Tool(symbol:app.presenting ? "arrow.down.forward.and.arrow.up.backward" : "arrow.up.left.and.arrow.down.right",
                 title:app.presenting ? "Exit full screen" : "Full screen") { app.fullscreen() }
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(.black.opacity(0.68),in:Capsule())
        .background(.ultraThinMaterial,in:Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18),lineWidth:1))
        .shadow(color:.black.opacity(0.24),radius:12,y:4)
        .padding(.horizontal,20).padding(.vertical,16)
        .preferredColorScheme(.dark)
        .fixedSize()
    }

    var options: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Picture").font(.headline)
                Spacer()
                Button("Load sample") { settings = false; app.sample() }.controlSize(.small)
            }
            Picker("Framing",selection:$app.fit) {
                Text("Fill").tag(false)
                Text("Fit").tag(true)
            }.pickerStyle(.segmented)
            HStack {
                Text("Depth")
                Slider(value:$app.gain,in:0...1.35)
                Text("\(Int(round(app.gain*100)))%").monospacedDigit().frame(width:44,alignment:.trailing)
            }
            HStack {
                Text("Prism")
                Slider(value:$app.prism,in:0...1)
                Text("\(Int(round(app.prism*100)))%").monospacedDigit().frame(width:44,alignment:.trailing)
            }
            Divider()
            if app.cameraOn {
                HStack {
                    Button("Recenter camera") { app.recenter() }
                    Spacer()
                    Toggle("Flip X",isOn:$app.reverse)
                }
                Divider()
            }
            Button {
                settings = false
                DispatchQueue.main.asyncAfter(deadline:.now()+0.2) { app.fullscreen(span:true) }
            } label: {
                Label("Span displays", systemImage:"display.2").frame(maxWidth:.infinity)
            }.disabled(app.screenCount < 2)
            Text(app.screenCount < 2 ? "Connect a second display in extended mode to stretch one scene across both screens." :
                    "Arrange your displays in System Settings to match their positions on your desk.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Divider()
            Toggle("Open at Login",isOn:Binding(get:{ app.openAtLogin },set:app.setOpenAtLogin))
                .toggleStyle(.switch).controlSize(.small)
                .onAppear { app.refreshLogin() }
            Text("Space pauses motion  ·  F toggles full screen")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(width:300)
    }
}

struct Status: View {
    @ObservedObject var app: Studio
    var body: some View {
        HStack(spacing:8) {
            if app.busy { ProgressView().controlSize(.small) }
            else if app.paused { Image(systemName:"pause.fill") }
            else if app.cameraOn { Circle().fill(app.faceFound ? .green : .orange).frame(width:8,height:8) }
            Text(app.busy ? "Building depth…" : app.paused ? "Paused" :
                 app.faceFound ? "Tracking head movement" : "Looking for a face…")
                .font(.system(size:12,weight:.medium))
        }
        .foregroundStyle(.white).padding(.horizontal,14).padding(.vertical,8)
        .background(.black.opacity(0.74),in:Capsule())
        .opacity(app.busy || app.paused || (app.cameraOn && (!app.presenting || !app.faceFound)) ? 1 : 0)
        .preferredColorScheme(.dark).fixedSize()
    }
}

// Selection stays local until the user confirms. Opening the sheet, changing
// the selection or cancelling never requests camera access.
struct WallpaperChoice: View {
    @State var camera: Bool
    let active: Bool
    let finish: (Decision) -> Void

    enum Decision { case cancel, stop, apply(Bool) }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Live wallpaper").font(.title2.weight(.semibold))
            Text("What should move the picture?").font(.body)
            Picker("Wallpaper motion",selection:$camera) {
                Label("Pointer",systemImage:"cursorarrow").tag(false)
                Label("Camera",systemImage:"video").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.large)
            Text(camera
                 ? "Head tracking keeps the camera on after you close the editor. It resumes when Parallax starts. Video stays on this Mac."
                 : "The wallpaper follows your pointer with the camera off. It keeps running in the menu bar when you close the editor.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal:false,vertical:true).frame(minHeight:48,alignment:.topLeading)
            HStack {
                if active { Button("Stop Wallpaper") { finish(.stop) } }
                Spacer()
                Button("Cancel") { finish(.cancel) }.keyboardShortcut(.cancelAction)
                Button(active ? "Save Wallpaper" : "Set Wallpaper") { finish(.apply(camera)) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width:420)
    }
}
