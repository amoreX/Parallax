import AppKit
for base in [16,32,128,256,512] {
    for scale in [1,2] {
        let w = base*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:w,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(w)/1024,y:CGFloat(w)/1024)
        let bg = NSBezierPath(roundedRect:NSRect(x:90,y:90,width:844,height:844),xRadius:187,yRadius:187)
        NSGradient(starting:NSColor(white:0.19,alpha:1),ending:NSColor(white:0.025,alpha:1))!.draw(in:bg,angle:-90)
        let palettes:[[NSColor]] = [[.systemBlue,.systemPurple],[.systemPink,.systemOrange],[.white,.cyan]]
        for i in 0..<3 {
            let y = CGFloat(369+i*141)
            let p = NSBezierPath()
            p.move(to:NSPoint(x:232,y:y+26))
            p.line(to:NSPoint(x:482,y:y+154))
            p.curve(to:NSPoint(x:542,y:y+154),controlPoint1:NSPoint(x:503,y:y+164),controlPoint2:NSPoint(x:521,y:y+164))
            p.line(to:NSPoint(x:792,y:y+26))
            p.curve(to:NSPoint(x:792,y:y-26),controlPoint1:NSPoint(x:820,y:y+12),controlPoint2:NSPoint(x:820,y:y-12))
            p.line(to:NSPoint(x:542,y:y-154))
            p.curve(to:NSPoint(x:482,y:y-154),controlPoint1:NSPoint(x:521,y:y-164),controlPoint2:NSPoint(x:503,y:y-164))
            p.line(to:NSPoint(x:232,y:y-26))
            p.curve(to:NSPoint(x:232,y:y+26),controlPoint1:NSPoint(x:204,y:y-12),controlPoint2:NSPoint(x:204,y:y+12))
            p.close()
            NSGradient(colors:palettes[i])!.draw(in:p,angle:24)
            NSColor(white:1,alpha:0.5).setStroke()
            p.lineWidth = 4
            p.stroke()
        }
        let suffix = scale == 1 ? "" : "@2x"
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/AppIcon.iconset/icon_\(base)x\(base)\(suffix).png"))
    }
}
