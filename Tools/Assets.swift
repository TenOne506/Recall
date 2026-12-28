import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let blue = NSColor(srgbRed: 0.13, green: 0.38, blue: 0.73, alpha: 1)
let ink = NSColor(srgbRed: 0.10, green: 0.15, blue: 0.23, alpha: 1)
let muted = NSColor(srgbRed: 0.32, green: 0.38, blue: 0.48, alpha: 1)
let white = NSColor.white

func icon(_ size: Int, _ scale: Int) throws {
    let px = size * scale
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let base = NSBezierPath(roundedRect: NSRect(x: 84, y: 84, width: 856, height: 856), xRadius: 196, yRadius: 196)
    NSGradient(starting: NSColor(srgbRed: 0.24, green: 0.57, blue: 0.95, alpha: 1), ending: blue)!.draw(in: base, angle: -90)
    white.setFill()
    let book = NSBezierPath()
    book.move(to: NSPoint(x: 230, y: 679))
    book.curve(to: NSPoint(x: 493, y: 629), controlPoint1: NSPoint(x: 332, y: 705), controlPoint2: NSPoint(x: 425, y: 675))
    book.line(to: NSPoint(x: 493, y: 286))
    book.curve(to: NSPoint(x: 230, y: 336), controlPoint1: NSPoint(x: 405, y: 344), controlPoint2: NSPoint(x: 307, y: 353))
    book.close(); book.fill()
    var flip = AffineTransform.identity
    flip.translate(x: 1024, y: 0); flip.scale(x: -1, y: 1)
    book.transform(using: flip); book.fill()
    blue.setFill()
    let tag = NSBezierPath()
    for (i, p) in [(613, 707),(613, 490),(654, 527),(695, 490),(695, 707)].enumerated() {
        let pt = CGPoint(x: p.0, y: p.1)
        if i == 0 { tag.move(to: pt) } else { tag.line(to: pt) }
    }
    tag.close(); tag.fill()
    NSGraphicsContext.restoreGraphicsState()
    let suffix = scale == 2 ? "@2x" : ""
    try image.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("Recall.iconset/icon_\(size)x\(size)\(suffix).png"))
}
for size in [16,32,128,256,512] { for scale in 1...2 { try icon(size,scale) } }

var bounds = CGRect(x: 0, y: 0, width: 600, height: 742)
let pdf = CGContext(out.appendingPathComponent("Normal.pdf") as CFURL, mediaBox: &bounds, nil)!
func text(_ str: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, color: NSColor = ink, face: String = "Songti SC", width: CGFloat = 492, center: Bool = false) {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 7
    style.alignment = center ? .center : .left
    (str as NSString).draw(with: CGRect(x: x, y: y, width: width, height: 120),
        options: [.usesLineFragmentOrigin,.usesFontLeading],
        attributes: [.font: NSFont(name: face, size: size) ?? .systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: style])
}
func rule(_ y: CGFloat) {
    NSColor(white: 0.86, alpha: 1).setFill()
    NSRect(x: 54, y: y, width: 492, height: 0.7).fill()
}
let pages = [
    ("正态分布与标准化","不同仪器的读数有不同的量纲。先减去均值，再除以标准差，就能用同一把尺子衡量一次读数偏离中心有多远。",
     "X ∼ N(μ, σ²)　⟹　Z = (X − μ) / σ ∼ N(0, 1)", "灌装误差",
     "一台灌装机每瓶的灌装量近似服从正态分布，均值为 500 mL，标准差为 4 mL。灌装量落在 496 至 504 mL 之间的概率约为 68.27%。",
     "标准化只改变位置和尺度。原变量不服从正态分布时，变换后也不会自动变成正态分布。"),
    ("从阈值读出尾部概率","还是这台灌装机。现在我们想知道：一瓶饮料少于 492 mL 的概率是多少？先把阈值换成标准分数。",
     "z = (492 − 500) / 4 = −2","低于下限",
     "记 Φ 为标准正态分布函数，则 P(X < 492) = Φ(−2) ≈ 0.0228。每一万瓶中，预计约有 228 瓶低于阈值。",
     "若改问超过 508 mL 的概率，利用对称性可知 1 − Φ(2) = Φ(−2)。"),
    ("反过来设计容差","希望把约 95% 的瓶子纳入以均值为中心的合格范围，应如何设置上下限？从标准正态分布的分位点出发。",
     "P(−1.96 ≤ Z ≤ 1.96) ≈ 0.95","双侧区间",
     "半宽为 1.96 × 4 = 7.84 mL。因此下限为 492.16 mL，上限为 507.84 mL。两端各占约 2.5%。",
     "这是单瓶灌装量的覆盖区间，不是未知总体均值的置信区间。")
]
for (i, p) in pages.enumerated() {
    pdf.beginPDFPage(nil)
    NSGraphicsContext.saveGraphicsState()
    pdf.translateBy(x: 0, y: bounds.height); pdf.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
    text("第三讲　连续型随机变量",54,40,12,color:muted,face:"PingFang SC")
    text("讲义　0\(i+1) / 03",456,40,12,color:muted,face:"PingFang SC")
    rule(69)
    text("3.\(i+1)",54,90,28,color:blue,face:"Georgia")
    text(p.0,108,88,26,face:"SongtiSC-Bold")
    text(p.1,54,142,16)
    NSColor(white: 0.97, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 54, y: 207, width: 492, height: 50), xRadius: 5, yRadius: 5).fill()
    text(p.2,54,221,18,face:"TimesNewRomanPS-ItalicMT",center:true)
    let lo: Double = [-1,-3.5,-1.96][i], hi: Double = [1,-2,1.96][i]
    func point(_ z: Double) -> CGPoint { CGPoint(x: 300 + z*63, y: 444-exp(-z*z/2)*119) }
    text("图 3.\(i+1)　标准正态密度与区间概率",54,280,13,face:"PingFangSC-Medium")
    let shade = NSBezierPath(); shade.move(to: CGPoint(x:point(lo).x,y:444))
    let curve = NSBezierPath(); curve.move(to:point(-3.6))
    for t in 0...400 {
        let a = Double(t)/400
        shade.line(to:point(lo+(hi-lo)*a)); curve.line(to:point(-3.6+7.2*a))
    }
    shade.line(to:CGPoint(x:point(hi).x,y:444)); shade.close()
    blue.withAlphaComponent(0.15).setFill(); shade.fill()
    blue.setStroke(); curve.lineWidth = 2.2; curve.stroke()
    rule(444)
    for z in -3...3 { text("\(z)",point(Double(z)).x-13,450,12,color:muted,face:"Georgia",width:26,center:true) }
    text(["68.27%","2.28%","95.00%"][i],i == 1 ? 94 : 250,i == 1 ? 398 : 383,17,color:blue,face:"Georgia-Bold",width:100,center:true)
    text("例　\(p.3)",54,492,17,face:"SongtiSC-Bold")
    text(p.4,54,526,16)
    rule(615)
    text("想一想　\(p.5)",54,634,14,color:muted)
    text("—　\(i+1)　—",54,698,12,color:muted,center:true)
    NSGraphicsContext.restoreGraphicsState()
    pdf.endPDFPage()
}
let sections: [[String: Any]] = pages.enumerated().map { i, page in
    [kCGPDFOutlineTitle as String: "3.\(i + 1)　\(page.0)", kCGPDFOutlineDestination as String: i + 1]
}
let lecture: [String: Any] = [kCGPDFOutlineTitle as String: "第三讲　连续型随机变量",
                              kCGPDFOutlineDestination as String: 1, kCGPDFOutlineChildren as String: sections]
CGPDFContextSetOutline(pdf, [kCGPDFOutlineChildren as String: [lecture]] as CFDictionary)
pdf.closePDF()
