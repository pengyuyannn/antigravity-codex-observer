import AppKit
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let w=n*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:w,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let g=NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.current=g
        g.cgContext.scaleBy(x:CGFloat(w)/1024,y:CGFloat(w)/1024)
        let p=NSBezierPath(roundedRect:NSRect(x:80,y:80,width:864,height:864),xRadius:196,yRadius:196)
        let colors=[NSColor(srgbRed:0.37,green:0.6,blue:1,alpha:1),NSColor(srgbRed:0.18,green:0.34,blue:0.93,alpha:1),NSColor(srgbRed:0.10,green:0.18,blue:0.63,alpha:1)]
        NSGradient(colors:colors)!.draw(in:p,angle:-72)
        let wave=NSBezierPath()
        wave.lineJoinStyle = .round;wave.lineCapStyle = .round;wave.lineWidth=64
        wave.move(to:NSPoint(x:212,y:512))
        for (x,y) in [(341,512),(428,747),(583,281),(681,512),(812,512)] {wave.line(to:NSPoint(x:x,y:y))}
        NSColor.white.setStroke();wave.stroke()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent("icon_\(n)x\(n)"+(scale==2 ? "@2x":"")+".png"))
    }
}
