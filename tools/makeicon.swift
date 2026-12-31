import AppKit
let S = 1024
let img = NSImage(size: NSSize(width: S, height: S))
img.lockFocus()
NSColor(red: 0.04, green: 0.02, blue: 0.07, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: S, height: S).fill()
let outer = NSBezierPath(roundedRect: NSRect(x: 110, y: 110, width: 804, height: 804), xRadius: 190, yRadius: 190)
outer.addClip()
let grad = NSGradient(colors: [
    NSColor(calibratedRed: 1.0, green: 0.31, blue: 0.85, alpha: 1),
    NSColor(calibratedRed: 0.70, green: 0.53, blue: 1.0, alpha: 1),
    NSColor(calibratedRed: 0.36, green: 0.88, blue: 1.0, alpha: 1)])!
grad.draw(in: NSRect(x: 110, y: 110, width: 804, height: 804), angle: 45)
NSColor(red: 0.04, green: 0.02, blue: 0.07, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 190, y: 190, width: 644, height: 644), xRadius: 150, yRadius: 150).fill()
let para = NSMutableParagraphStyle(); para.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 170, weight: .black),
    .foregroundColor: NSColor.white, .paragraphStyle: para]
let s = NSAttributedString(string: "CV", attributes: attrs)
let sz = s.size()
s.draw(at: NSPoint(x: (Double(S) - sz.width) / 2, y: (Double(S) - sz.height) / 2 - 10))
img.unlockFocus()
guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else { fatalError("icon") }
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("icon written")
