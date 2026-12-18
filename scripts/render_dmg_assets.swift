import AppKit
import CoreGraphics
import Foundation

private enum RenderError: Error, CustomStringConvertible {
    case usage(String)
    case bitmapCreationFailed
    case pngEncodingFailed
    case symbolUnavailable(String)
    case iconLoadFailed(String)
    case iconApplyFailed(String)

    var description: String {
        switch self {
        case .usage(let msg): return msg
        case .bitmapCreationFailed: return "Failed to allocate NSBitmapImageRep"
        case .pngEncodingFailed: return "Failed to encode PNG output"
        case .symbolUnavailable(let name): return "Unavailable SF Symbol: \(name)"
        case .iconLoadFailed(let path): return "Failed to load icon image at \(path)"
        case .iconApplyFailed(let path): return "Failed to apply custom icon to \(path)"
        }
    }
}

private func renderBitmap(
    pixelWidth: Int,
    pixelHeight: Int,
    pointSize: NSSize,
    draw: (CGContext) throws -> Void
) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw RenderError.bitmapCreationFailed
    }
    rep.size = pointSize

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw RenderError.bitmapCreationFailed
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    try draw(nsCtx.cgContext)
    NSGraphicsContext.restoreGraphicsState()

    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw RenderError.pngEncodingFailed
    }
    return data
}

private func topRect(_ x: CGFloat, _ topY: CGFloat, _ w: CGFloat, _ h: CGFloat, canvasHeight: CGFloat) -> CGRect {
    CGRect(x: x, y: canvasHeight - topY - h, width: w, height: h)
}

private func configuredSymbol(
    _ name: String,
    pointSize: CGFloat,
    weight: NSFont.Weight,
    color: NSColor
) throws -> NSImage {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
        throw RenderError.symbolUnavailable(name)
    }
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(NSImage.SymbolConfiguration(hierarchicalColor: color))
    return base.withSymbolConfiguration(config) ?? base
}

private func drawText(
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment = .left
) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineBreakMode = .byTruncatingTail

    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style,
    ]
    NSAttributedString(string: text, attributes: attrs)
        .draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
}

// Finder's icon positions are measured from the content edge, below the title bar.
private enum Layout {
    static let canvas = NSSize(width: 520, height: 332)
    static let iconSize: CGFloat = 104
    static let app = CGPoint(x: 140, y: 90)
    static let applications = CGPoint(x: canvas.width - app.x, y: app.y)
    static let guide = CGPoint(x: 426, y: 230)
    static let dividerY: CGFloat = 200

    static var finderArguments: String {
        [canvas.width, canvas.height, iconSize, app.x, applications.x, app.y, guide.x, guide.y]
            .map { String(Int($0)) }.joined(separator: " ") + "\n"
    }
}

private func drawBackground(cg: CGContext, size: NSSize) throws {
    let w = size.width
    let h = size.height
    let white = NSColor(srgbRed: 0.989, green: 0.991, blue: 1, alpha: 1)
    cg.setFillColor(white.cgColor)
    cg.fill(CGRect(origin: .zero, size: size))

    // A soft reflection of the Applications folder fades into the paper.
    let blue = NSColor(srgbRed: 0.49, green: 0.78, blue: 1, alpha: 1)
    if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        blue.withAlphaComponent(0.22).cgColor, blue.withAlphaComponent(0).cgColor
    ] as CFArray, locations: nil) {
        let origin = CGPoint(x: Layout.applications.x, y: h + 36)
        cg.drawRadialGradient(glow, startCenter: origin, startRadius: 0,
                              endCenter: origin, endRadius: 306, options: [])
    }

    let arrow = try configuredSymbol("arrow.right", pointSize: 28, weight: .medium,
                                     color: NSColor(srgbRed: 0.55, green: 0.61, blue: 0.69, alpha: 1))
    arrow.draw(in: topRect((w - arrow.size.width) / 2, Layout.app.y - arrow.size.height / 2,
                           arrow.size.width, arrow.size.height, canvasHeight: h))

    let inset: CGFloat = 36
    cg.setFillColor(NSColor.black.withAlphaComponent(0.10).cgColor)
    cg.fill(topRect(inset, Layout.dividerY, w - 2 * inset, 1, canvasHeight: h))
    let midY = (Layout.dividerY + h) / 2
    let textWidth = Layout.guide.x - Layout.iconSize / 2 - inset
    drawText(
        "打不开 Contexts？请双击指南",
        in: topRect(inset, midY - 22, textWidth, 21, canvasHeight: h),
        font: .systemFont(ofSize: 14, weight: .medium),
        color: NSColor(srgbRed: 0.18, green: 0.19, blue: 0.22, alpha: 1)
    )
    drawText(
        "Can’t open Contexts? Double-click the guide.",
        in: topRect(inset, midY + 3, textWidth, 20, canvasHeight: h),
        font: .systemFont(ofSize: 13),
        color: NSColor(srgbRed: 0.37, green: 0.39, blue: 0.43, alpha: 1)
    )
}

private func drawGuideIcon(cg: CGContext, size: NSSize) throws {
    cg.clear(CGRect(origin: .zero, size: size))
    // Finder uses one icon size for all files. Keep Help small and close to its label.
    let scale = size.width / Layout.iconSize
    cg.scaleBy(x: scale, y: scale)
    let disc = CGRect(x: 30, y: 5, width: 44, height: 44)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -1.5 * scale), blur: 3 * scale,
                 color: NSColor.black.withAlphaComponent(0.13).cgColor)
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillEllipse(in: disc)
    cg.restoreGState()
    cg.setStrokeColor(NSColor.black.withAlphaComponent(0.10).cgColor)
    cg.setLineWidth(0.6)
    cg.strokeEllipse(in: disc)

    let mark = try configuredSymbol("questionmark", pointSize: 24, weight: .semibold,
                                    color: NSColor(srgbRed: 0.05, green: 0.47, blue: 0.97, alpha: 1))
    mark.draw(in: CGRect(x: disc.midX - mark.size.width / 2, y: disc.midY - mark.size.height / 2,
                         width: mark.size.width, height: mark.size.height))
}

// An offline HTML file has no access to AppKit. Embed 3x alpha masks so
// controls can tint the system symbols with their text in either appearance.
private func renderGuide() throws -> String {
    let template = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "dmg_guide.html")
    var html = try String(contentsOf: template, encoding: .utf8)
    for match in html.matches(of: #/\{\{sf:([a-z0-9.]+)\}\}/#).reversed() {
        let name = String(match.1)
        let symbol = try configuredSymbol(name, pointSize: 18, weight: .medium, color: .black)
        let side = ceil(max(symbol.size.width, symbol.size.height))
        let bitmap = try renderBitmap(
            pixelWidth: Int(side) * 3, pixelHeight: Int(side) * 3,
            pointSize: NSSize(width: side, height: side)
        ) { cg in
            cg.clear(CGRect(x: 0, y: 0, width: side, height: side))
            symbol.draw(at: CGPoint(x: (side - symbol.size.width) / 2, y: (side - symbol.size.height) / 2),
                        from: .zero, operation: .sourceOver, fraction: 1)
        }
        html.replaceSubrange(match.range, with: bitmap.base64EncodedString())
    }
    return html
}

private func drawPreviewComposite(cg: CGContext, size: NSSize, appPath: String) throws {
    try drawBackground(cg: cg, size: size)

    let guideIconData = try renderBitmap(pixelWidth: 512, pixelHeight: 512, pointSize: NSSize(width: 512, height: 512)) { iconCG in
        try drawGuideIcon(cg: iconCG, size: NSSize(width: 512, height: 512))
    }
    guard let guideImage = NSImage(data: guideIconData) else {
        throw RenderError.bitmapCreationFailed
    }

    let appIcon = NSWorkspace.shared.icon(forFile: URL(filePath: appPath).path)
    let appsFolderIcon = NSWorkspace.shared.icon(forFile: "/Applications")
    let h = size.height

    let items: [(image: NSImage, center: CGPoint, label: String)] = [
        (appIcon, Layout.app, URL(filePath: appPath).deletingPathExtension().lastPathComponent),
        (appsFolderIcon, Layout.applications, "Applications"),
        (guideImage, Layout.guide, "指南 Guide"),
    ]

    let side = Layout.iconSize
    for item in items {
        let iconRect = topRect(item.center.x - side / 2, item.center.y - side / 2, side, side, canvasHeight: h)
        item.image.draw(in: iconRect)
        let labelRect = topRect(item.center.x - 72, item.center.y + side / 2 + 9, 144, 20, canvasHeight: h)
        drawText(
            item.label,
            in: labelRect,
            font: NSFont.systemFont(ofSize: 12, weight: .regular),
            color: NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1),
            alignment: .center
        )
    }
}

private func main() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let mode = args.first else {
        throw RenderError.usage("Usage: render_dmg_assets.swift --out <dir> | --apply-icon <icon.png> <target> | --preview-composite <app_path> <out_png>")
    }

    let canvasSize = Layout.canvas
    let width = Int(canvasSize.width)
    let height = Int(canvasSize.height)

    switch mode {
    case "--out":
        guard args.count == 2 else {
            throw RenderError.usage("Usage: render_dmg_assets.swift --out <dir>")
        }
        let outDir = URL(filePath: args[1], directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let bg1x = try renderBitmap(pixelWidth: width, pixelHeight: height, pointSize: canvasSize) { cg in
            try drawBackground(cg: cg, size: canvasSize)
        }
        let bg2x = try renderBitmap(pixelWidth: width * 2, pixelHeight: height * 2, pointSize: canvasSize) { cg in
            try drawBackground(cg: cg, size: canvasSize)
        }
        let iconSize = NSSize(width: 512, height: 512)
        let guideIcon = try renderBitmap(pixelWidth: 512, pixelHeight: 512, pointSize: iconSize) { cg in
            try drawGuideIcon(cg: cg, size: iconSize)
        }

        try Layout.finderArguments.write(to: outDir.appending(path: "layout.txt"), atomically: true, encoding: .utf8)
        try bg1x.write(to: outDir.appending(path: "background@1x.png"))
        try bg2x.write(to: outDir.appending(path: "background@2x.png"))
        try guideIcon.write(to: outDir.appending(path: "guide_icon.png"))
        try renderGuide().write(to: outDir.appending(path: "guide.html"), atomically: true, encoding: .utf8)

    case "--preview-composite":
        guard args.count == 3 else {
            throw RenderError.usage("Usage: render_dmg_assets.swift --preview-composite <app_path> <out_png>")
        }
        let outURL = URL(filePath: args[2], directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let composite = try renderBitmap(pixelWidth: width * 2, pixelHeight: height * 2, pointSize: canvasSize) { cg in
            try drawPreviewComposite(cg: cg, size: canvasSize, appPath: args[1])
        }
        try composite.write(to: outURL)

    case "--apply-icon":
        guard args.count == 3 else {
            throw RenderError.usage("Usage: render_dmg_assets.swift --apply-icon <icon.png> <target>")
        }
        let iconPath = args[1]
        let targetPath = args[2]
        guard let image = NSImage(contentsOfFile: iconPath) else {
            throw RenderError.iconLoadFailed(iconPath)
        }
        let ok = NSWorkspace.shared.setIcon(image, forFile: targetPath, options: [])
        guard ok else {
            throw RenderError.iconApplyFailed(targetPath)
        }

    default:
        throw RenderError.usage("Unknown mode: \(mode)")
    }
}

do {
    try main()
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
