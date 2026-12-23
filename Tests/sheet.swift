// Stacks every snapshot into one picture:  build/sheet out.png in1.png in2.png ...
import AppKit
let images = CommandLine.arguments.dropFirst(2).compactMap { NSImage(contentsOfFile: $0) }
let size = CGSize(width: images.map(\.size.width).max()!, height: images.map(\.size.height).reduce(0, +))
let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
out.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
var y = size.height
for image in images { y -= image.size.height; image.draw(in: CGRect(origin: CGPoint(x: 0, y: y), size: image.size)) }
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
