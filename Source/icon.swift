import AppKit
for length in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=length*scale
        let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:b)
        let t=NSAffineTransform(); t.scale(by:CGFloat(n)/1024); t.concat()
        let a=NSBezierPath(roundedRect:NSRect(x:93,y:93,width:838,height:838),xRadius:196,yRadius:196)
        NSGradient(starting:NSColor(srgbRed:0.02,green:0.53,blue:0.44,alpha:1),ending:NSColor(srgbRed:0.015,green:0.27,blue:0.30,alpha:1))!.draw(in:a,angle:-62)
        for (i,h) in [138,315,474,258,140].enumerated() {
            (i==4 ? NSColor(srgbRed:0.72,green:0.96,blue:0.72,alpha:1) : NSColor.white).setFill()
            NSBezierPath(roundedRect:NSRect(x:236+i*120,y:512-h/2,width:72,height:h),xRadius:36,yRadius:36).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name="JianJi.iconset/icon_\(length)x\(length)"+(scale==1 ? "" : "@2x")+".png"
        try b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name))
    }
}
