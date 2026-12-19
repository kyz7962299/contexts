import AppKit

/// All measurements are in screen coordinates. The transparent shadow padding
/// may extend beyond the visible frame, but the pill itself must stay inside.
enum FloatingToastLayout {
    static let margin: CGFloat = 18

    static func resized(_ rect: NSRect, height: CGFloat, edge: NSRectEdge, visible: NSRect) -> NSRect {
        let delta = height - rect.height
        var result = rect
        result.size.height = height
        switch edge {
        case .minY: result.origin.y -= delta
        case .maxY: break
        case .minX, .maxX:
            result.origin.y = max(visible.minY, min(visible.maxY - height, rect.midY - height / 2))
        @unknown default: break
        }
        return result
    }

    static func frame(size: NSSize, edge: NSRectEdge, anchor: NSRect,
                      visible: NSRect, avoiding other: NSRect?) -> NSRect {
        let safe = visible.insetBy(dx: 8, dy: 6)
        let width = size.width - 2 * margin
        let height = size.height - 2 * margin
        let gap: CGFloat = 8
        let x = min(max(safe.minX, round(anchor.midX - width / 2)), safe.maxX - width)
        let y = min(max(safe.minY, round(anchor.minY + 8)), safe.maxY - height)
        let below = NSRect(x: x, y: floor(anchor.minY - gap - height), width: width, height: height)
        let above = NSRect(x: x, y: ceil(anchor.maxY + gap), width: width, height: height)
        let left = NSRect(x: floor(anchor.minX - gap - width), y: y, width: width, height: height)
        let right = NSRect(x: ceil(anchor.maxX + gap), y: y, width: width, height: height)
        let sides = anchor.midX <= safe.midX ? [right, left] : [left, right]
        // The bottom Dock already occupies the strip under the pointer.
        // Keep that edge attached, and place the pill beside the lower corner.
        let candidates = edge == .maxY ? sides + [below, above] : [below] + sides + [above]
        for pill in candidates where safe.contains(pill) && other?.intersects(pill) != true {
            return pill.insetBy(dx: -margin, dy: -margin)
        }

        // Two large popovers on a small display can occupy all four sides.
        // Prefer a free strip along the display boundary over covering controls.
        let bottom = NSRect(x: x, y: safe.minY, width: width, height: height)
        let top = NSRect(x: x, y: safe.maxY - height, width: width, height: height)
        let fallback = [bottom, top].first { !$0.intersects(anchor) && other?.intersects($0) != true }
        return (fallback ?? bottom).insetBy(dx: -margin, dy: -margin)
    }
}
