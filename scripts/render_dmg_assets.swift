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

private func drawBackground(cg: CGContext, size: NSSize) throws {
    let h = size.height
    let w = size.width
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Upper drag stage (topY 0..240): calm neutral Apple silver-white
    let stageRect = topRect(0, 0, w, 240, canvasHeight: h)
    cg.saveGState()
    cg.clip(to: stageRect)
    let stageColors = [
        NSColor(srgbRed: 0.965, green: 0.965, blue: 0.973, alpha: 1).cgColor,
        NSColor(srgbRed: 0.949, green: 0.949, blue: 0.961, alpha: 1).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: stageColors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: 0, y: stageRect.maxY),
            end: CGPoint(x: 0, y: stageRect.minY),
            options: []
        )
    }
    cg.restoreGState()

    let ink = NSColor(srgbRed: 0.22, green: 0.22, blue: 0.24, alpha: 1)
    let muted = NSColor(srgbRed: 0.36, green: 0.36, blue: 0.38, alpha: 1)
    drawText(
        "将 Contexts 拖到「应用程序」",
        in: topRect(0, 24, w, 23, canvasHeight: h),
        font: .systemFont(ofSize: 16, weight: .medium), color: ink, alignment: .center
    )
    drawText(
        "Drag Contexts to Applications",
        in: topRect(0, 48, w, 20, canvasHeight: h),
        font: .systemFont(ofSize: 14), color: muted, alignment: .center
    )

    // Finder places the icon center 32 pt below the stored y coordinate.
    let arrow = try configuredSymbol(
        "arrow.right",
        pointSize: 24,
        weight: .light,
        color: NSColor(srgbRed: 0.682, green: 0.682, blue: 0.706, alpha: 1)
    )
    let arrowSize = arrow.size
    arrow.draw(
        in: topRect(
            (w - arrowSize.width) / 2,
            136 - arrowSize.height / 2,
            arrowSize.width,
            arrowSize.height,
            canvasHeight: h
        )
    )

    // Quiet bottom strip (topY 240..400) with 1pt hairline divider
    let footerRect = topRect(0, 240, w, h - 240, canvasHeight: h)
    cg.saveGState()
    cg.setFillColor(NSColor(srgbRed: 0.925, green: 0.925, blue: 0.937, alpha: 1).cgColor)
    cg.fill(footerRect)
    cg.restoreGState()

    cg.saveGState()
    cg.setStrokeColor(NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08).cgColor)
    cg.setLineWidth(1.0)
    let dividerY = h - 240.5
    cg.move(to: CGPoint(x: 0, y: dividerY))
    cg.addLine(to: CGPoint(x: w, y: dividerY))
    cg.strokePath()
    cg.restoreGState()

    drawText(
        "如果 macOS 提示无法验证 Contexts，请打开右侧指南。",
        in: topRect(30, 298, 406, 22, canvasHeight: h),
        font: .systemFont(ofSize: 13.5, weight: .medium), color: ink
    )
    drawText(
        "If macOS can’t verify Contexts, open the guide on the right.",
        in: topRect(30, 322, 406, 20, canvasHeight: h),
        font: .systemFont(ofSize: 13), color: muted
    )
}

private func drawGuideIcon(cg: CGContext, size: NSSize) throws {
    cg.clear(CGRect(origin: .zero, size: size))

    let symbol = try configuredSymbol(
        "questionmark.text.page",
        pointSize: 205,
        weight: .regular,
        color: NSColor(srgbRed: 0.34, green: 0.34, blue: 0.37, alpha: 1)
    )
    let symSize = symbol.size
    let target = CGRect(
        x: (size.width - symSize.width) / 2,
        y: (size.height - symSize.height) / 2 - 48,
        width: symSize.width,
        height: symSize.height
    )
    symbol.draw(in: target)
}

private func drawPreviewComposite(cg: CGContext, size: NSSize, appPath: String) throws {
    try drawBackground(cg: cg, size: size)

    let guideIconData = try renderBitmap(pixelWidth: 512, pixelHeight: 512, pointSize: NSSize(width: 512, height: 512)) { iconCG in
        try drawGuideIcon(cg: iconCG, size: NSSize(width: 512, height: 512))
    }
    guard let guideImage = NSImage(data: guideIconData) else {
        throw RenderError.bitmapCreationFailed
    }

    let appIcon = NSWorkspace.shared.icon(forFile: appPath)
    let appsFolderIcon = NSWorkspace.shared.icon(forFile: "/Applications")
    let h = size.height

    let items: [(image: NSImage, cx: CGFloat, cyTop: CGFloat, label: String)] = [
        (appIcon, 166, 136, URL(filePath: appPath).deletingPathExtension().lastPathComponent),
        (appsFolderIcon, 434, 136, "Applications"),
        (guideImage, 512, 300, "指南 Guide"),
    ]

    for item in items {
        let iconRect = topRect(item.cx - 52, item.cyTop - 52, 104, 104, canvasHeight: h)
        item.image.draw(in: iconRect)
        let labelRect = topRect(item.cx - 72, item.cyTop + 60, 144, 20, canvasHeight: h)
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

    let canvasSize = NSSize(width: 600, height: 400)

    switch mode {
    case "--out":
        guard args.count == 2 else {
            throw RenderError.usage("Usage: render_dmg_assets.swift --out <dir>")
        }
        let outDir = URL(filePath: args[1], directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let bg1x = try renderBitmap(pixelWidth: 600, pixelHeight: 400, pointSize: canvasSize) { cg in
            try drawBackground(cg: cg, size: canvasSize)
        }
        let bg2x = try renderBitmap(pixelWidth: 1200, pixelHeight: 800, pointSize: canvasSize) { cg in
            try drawBackground(cg: cg, size: canvasSize)
        }
        let iconSize = NSSize(width: 512, height: 512)
        let guideIcon = try renderBitmap(pixelWidth: 512, pixelHeight: 512, pointSize: iconSize) { cg in
            try drawGuideIcon(cg: cg, size: iconSize)
        }

        try bg1x.write(to: outDir.appending(path: "background@1x.png"))
        try bg2x.write(to: outDir.appending(path: "background@2x.png"))
        try guideIcon.write(to: outDir.appending(path: "guide_icon.png"))

    case "--preview-composite":
        guard args.count == 3 else {
            throw RenderError.usage("Usage: render_dmg_assets.swift --preview-composite <app_path> <out_png>")
        }
        let outURL = URL(filePath: args[2], directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let composite = try renderBitmap(pixelWidth: 1200, pixelHeight: 800, pointSize: canvasSize) { cg in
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
