// Build-time vector artwork. Only the finished .icns goes in the bundle.
import AppKit

let dir = URL(fileURLWithPath:"build/PasteAnything.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for pt in [16,32,128,256,512] {
    for scale in 1...2 {
        let n = pt*scale
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,
            samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep:rep)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        func rounded(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
        }
        let navy = NSColor(srgbRed:0.075,green:0.14,blue:0.26,alpha:1)
        let mint = NSColor(srgbRed:0.25,green:0.92,blue:0.75,alpha:1)
        NSGradient(starting:NSColor(srgbRed:0.18,green:0.31,blue:0.5,alpha:1),ending:navy)!
            .draw(in:rounded(92,92,840,840,193),angle:-70)
        NSColor.white.setFill()
        rounded(280,222,464,552,86).fill()
        navy.setFill()
        rounded(370,688,284,112,46).fill()
        mint.setFill()
        rounded(395,718,234,82,37).fill()
        navy.setFill()
        rounded(359,565,260,43,21).fill()
        rounded(359,467,173,43,21).fill()
        navy.setStroke()
        let dot = rounded(534,187,278,278,139)
        dot.lineWidth = 34
        dot.stroke()
        mint.setFill()
        dot.fill()
        navy.setFill()
        rounded(597,306,152,40,20).fill()
        rounded(653,250,40,152,20).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(pt)x\(pt)" + (scale == 1 ? "" : "@2x") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
    }
}
