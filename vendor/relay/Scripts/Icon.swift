import AppKit
let directory = URL(fileURLWithPath:CommandLine.arguments[1])
// --phone writes the single full-bleed picture that iOS rounds by itself.
let phone = CommandLine.arguments.contains("--phone")
for base in phone ? [1024] : [16,32,128,256,512] {
    for scale in phone ? [1] : [1,2] {
        let pixels = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        let shape = NSBezierPath(roundedRect:NSRect(x:84,y:84,width:856,height:856),xRadius:211,yRadius:211)
        // Plain rows keep the picture small. A gradient fill adds noise that does not compress.
        if phone {
            for row in 0..<1024 {
                let t = CGFloat(row)/1023
                NSColor(srgbRed:0.04+0.11*t,green:0.08+0.21*t,blue:0.11+0.29*t,alpha:1).setFill()
                NSRect(x:0,y:row,width:1024,height:1).fill()
            }
        } else { NSGradient(starting:NSColor(red:0.15,green:0.29,blue:0.40,alpha:1),ending:NSColor(red:0.04,green:0.08,blue:0.11,alpha:1))!.draw(in:shape,angle:-72) }
        let ice = NSColor(srgbRed:0.61,green:0.85,blue:0.98,alpha:1)
        for (i,height) in [160,325,490,290,150].enumerated() {
            (i == 2 ? NSColor.white : ice).setFill()
            let center = 512 + [0,-32,0,48,0][i]
            NSBezierPath(roundedRect:NSRect(x:258+i*111,y:center-height/2,width:64,height:height),xRadius:32,yRadius:32).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = phone ? "icon.png" : "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent(name))
    }
}
