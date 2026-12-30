import AppKit

// Finder lays the real draggable app and Applications alias over the arrow.
for scale in [1, 2] {
    let width = 640, height = 384
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:width*scale, pixelsHigh:height*scale,
        bitsPerSample:8, samplesPerPixel:4, hasAlpha:true, isPlanar:false, colorSpaceName:.deviceRGB,
        bytesPerRow:0, bitsPerPixel:0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(scale), y:CGFloat(scale))

    func rgb(_ value: Int) -> NSColor {
        NSColor(srgbRed:CGFloat(value>>16)/255, green:CGFloat((value>>8)&255)/255,
                blue:CGFloat(value&255)/255, alpha:1)
    }
    func label(_ text: String, top: CGFloat, size: CGFloat, weight: NSFont.Weight, color: Int) {
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize:size, weight:weight), .foregroundColor: rgb(color)
        ]
        let dimensions = text.size(withAttributes: style)
        precondition(dimensions.width < 610)
        text.draw(at:NSPoint(x:(640-dimensions.width)/2, y:384-top-dimensions.height), withAttributes:style)
    }
    let canvas = NSRect(x:0, y:0, width:640, height:384)
    NSGradient(colors:[rgb(0xE1F7FF),rgb(0xF3F1FF),rgb(0xFDE9F5)])!.draw(in:canvas, angle:18)
    label("Install Parallax", top:27, size:29, weight:.bold, color:0x161934)
    label("Drag Parallax into Applications, then open it from there.", top:71, size:15, weight:.medium, color:0x424563)
    let arrow = NSBezierPath()
    arrow.move(to:.init(x:279,y:209))
    arrow.line(to:.init(x:361,y:209))
    arrow.move(to:.init(x:347,y:223))
    arrow.line(to:.init(x:361,y:209))
    arrow.line(to:.init(x:347,y:195))
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 4
    rgb(0x6454C8).setStroke()
    arrow.stroke()

    rgb(0x20203E).setFill()
    NSRect(x:0,y:0,width:640,height:104).fill()
    label("If macOS can’t verify the developer", top:298, size:15, weight:.semibold, color:0xFFFFFF)
    label("If you trust this download, go to System Settings → Privacy & Security.", top:324, size:14, weight:.regular, color:0xE3E2F6)
    label("Choose Open Anyway for Parallax and confirm Open.", top:345, size:14, weight:.regular, color:0xE3E2F6)
    let name = scale == 1 ? "installer.png" : "installer@2x.png"
    try bitmap.representation(using:.png, properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name))
}
