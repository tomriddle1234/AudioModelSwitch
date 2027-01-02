import AppKit
let dir = URL(fileURLWithPath:".build/Monitor.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = size*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,
                samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        let tr = NSAffineTransform()
        tr.scale(by:CGFloat(n)/1024)
        tr.concat()
        let panel = NSBezierPath(roundedRect:NSRect(x:88,y:88,width:848,height:848),xRadius:192,yRadius:192)
        NSGradient(starting:NSColor(red:0.13,green:0.22,blue:0.26,alpha:1),ending:NSColor(red:0.05,green:0.075,blue:0.11,alpha:1))!.draw(in:panel,angle:-60)
        NSColor.white.withAlphaComponent(0.12).setStroke()
        panel.lineWidth = 6
        panel.stroke()
        NSColor(red:0.38,green:0.87,blue:0.76,alpha:1).setFill()
        for (i,height) in [140,325,510,246,390,222,114].enumerated() {
            let h = CGFloat(height)
            NSBezierPath(roundedRect:NSRect(x:512+CGFloat(i-3)*92-28,y:512-h/2,width:56,height:h),xRadius:28,yRadius:28).fill()
        }
        NSColor(red:0.98,green:0.76,blue:0.4,alpha:1).setFill()
        NSBezierPath(ovalIn:NSRect(x:755,y:734,width:68,height:68)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x":"") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
    }
}
