// Draws the picture behind the install window and tells Finder how to lay it out:
// swift window.swift "/Volumes/Next Up" "Next Up.app" "Applications" "If macOS stops it.txt"
import AppKit

let args = CommandLine.arguments, volume = URL(filePath: args[1]), names = Array(args[2...])
let size = NSSize(width: 600, height: 452), places = [NSPoint(x: 160, y: 190), NSPoint(x: 440, y: 190), NSPoint(x: 300, y: 344)]

// MARK: The picture

func draw(_ scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.translateBy(x: 0, y: size.height)
    c.scaleBy(x: 1, y: -1)
    func color(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
    // The two sides of the panel: yellow above, and white where the edge gives way.
    c.setFillColor(color(0xFCFCF8))
    c.fill(CGRect(origin: .zero, size: size))
    c.setFillColor(color(0xFFDB57))
    c.move(to: .zero)
    c.addLine(to: CGPoint(x: 600, y: 0))
    c.addLine(to: CGPoint(x: 600, y: 270))
    c.addQuadCurve(to: CGPoint(x: 0, y: 270), control: CGPoint(x: 300, y: 302))
    c.fillPath()
    // From the app to the folder.
    c.setStrokeColor(color(0x1D1A10))
    c.setLineWidth(3)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.move(to: CGPoint(x: 262, y: 180))
    c.addLine(to: CGPoint(x: 338, y: 180))
    c.move(to: CGPoint(x: 324, y: 166))
    c.addLine(to: CGPoint(x: 338, y: 180))
    c.addLine(to: CGPoint(x: 324, y: 194))
    c.strokePath()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let text = NSAttributedString(string: "Drag Next Up to Applications", attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .bold), .foregroundColor: NSColor(cgColor: color(0x1D1A10))!])
    text.draw(at: NSPoint(x: (size.width - text.size().width) / 2, y: 44))
    return rep
}
let folder = volume.appending(path: ".background"), picture = folder.appending(path: "window.tiff")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try NSBitmapImageRep.representationOfImageReps(in: [draw(1), draw(2)], using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!.write(to: picture)

// MARK: The layout, in the format of Finder's .DS_Store

extension Data {
    mutating func add(_ n: Int) { Swift.withUnsafeBytes(of: UInt32(n).bigEndian) { append(contentsOf: $0) } }
    mutating func add(_ s: String) { append(contentsOf: s.utf8) }
}
func record(_ name: String, _ code: String, _ type: String, _ value: Data) -> Data {
    var d = Data()
    d.add(name.utf16.count)
    for u in name.utf16 { d.append(UInt8(u >> 8)); d.append(UInt8(u & 255)) }
    d.add(code); d.add(type)
    if type == "blob" { d.add(value.count) }
    return d + value
}
func plist(_ o: [String: Any]) throws -> Data { try PropertyListSerialization.data(fromPropertyList: o, format: .binary, options: 0) }
var one = Data(); one.add(1)
var records = [
    record(".", "bwsp", "blob", try plist(["WindowBounds": "{{200, 160}, {\(Int(size.width)), \(Int(size.height) + 28)}}", "ShowSidebar": false, "ContainerShowSidebar": false, "ShowToolbar": false, "ShowStatusBar": false, "ShowPathbar": false, "ShowTabView": false])),
    record(".", "icvl", "type", Data("icnv".utf8)),
    record(".", "icvp", "blob", try plist(["viewOptionsVersion": 1, "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0, "arrangeBy": "none", "iconSize": 104.0, "textSize": 13.0, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "labelOnBottom": true, "showIconPreview": true, "showItemInfo": false, "scrollPositionX": 0.0, "scrollPositionY": 0.0])),
    record(".", "pBBk", "blob", try picture.bookmarkData(options: .withoutImplicitSecurityScope)),
    record(".", "vSrn", "long", one),
]
for (name, at) in zip(names, places).sorted(by: { $0.0.lowercased() < $1.0.lowercased() }) {
    var d = Data()
    d.add(Int(at.x)); d.add(Int(at.y)); d.add(0xFFFF_FFFF); d.add(0xFFFF_0000)
    records.append(record(name, "Iloc", "blob", d))
}
var node = Data()
node.add(0); node.add(records.count)
records.forEach { node.append($0) }
precondition(node.count <= 4096)

// Blocks have sizes that are powers of two, and each address holds the power in its last bits.
var info = Data()
info.add(3); info.add(0)
for address in [2048 | 11, 32 | 5, 4096 | 12] { info.add(address) }
info.append(Data(count: 253 * 4))
info.add(1); info.append(4); info.add("DSDB"); info.add(1)
for power in 0..<32 { if (6...10).contains(power) || (13...30).contains(power) { info.add(1); info.add(1 << power) } else { info.add(0) } }
var file = Data(count: 8192 + 4)
func put(_ d: Data, at: Int) { file.replaceSubrange(at + 4 ..< at + 4 + d.count, with: d) }
file[3] = 1
var head = Data("Bud1".utf8)
head.add(2048); head.add(2048); head.add(2048)
put(head, at: 0)
var tree = Data()
for n in [2, 0, records.count, 1, 4096] { tree.add(n) }
put(tree, at: 32)
put(info, at: 2048)
put(node, at: 4096)
try file.write(to: volume.appending(path: ".DS_Store"))
