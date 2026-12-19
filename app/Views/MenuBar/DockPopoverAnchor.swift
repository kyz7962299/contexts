import AppKit

/// A Dock click supplies a screen point, not an NSView. Give the existing
/// transient popover a non-interactive anchor on the same display.
@MainActor
final class DockPopoverAnchor {
    private let panel: NSPanel

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 2, height: 2),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace, .fullScreenAuxiliary]
    }

    func show(_ popover: NSPopover, onPosition: (NSRectEdge) -> Void) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main,
              let view = panel.contentView else { return }
        let (point, edge) = Self.position(screen: screen.frame, visible: screen.visibleFrame, pointer: pointer, orientation: Self.orientation)
        onPosition(edge)
        panel.setFrameOrigin(NSPoint(x: point.x - 1, y: point.y - 1))
        panel.orderFront(nil)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
        if !popover.isShown { hide() }
    }

    func hide() {
        panel.orderOut(nil)
    }

    private static var orientation: String? {
        UserDefaults.standard.persistentDomain(forName: "com.apple.dock")?["orientation"] as? String
    }

    static func position(screen: NSRect, visible: NSRect, pointer: NSPoint, orientation: String? = nil) -> (NSPoint, NSRectEdge) {
        let left = visible.minX - screen.minX
        let right = screen.maxX - visible.maxX
        let bottom = visible.minY - screen.minY
        let dx = pointer.x - screen.minX
        let rx = screen.maxX - pointer.x
        let dy = pointer.y - screen.minY

        // A launcher or Dock menu action can leave the pointer far from an
        // auto-hidden Dock. A visible Stage Manager strip is not a second Dock.
        let side: NSRectEdge
        switch orientation {
        case "left": side = .maxX
        case "right": side = .minX
        case "bottom": side = .maxY
        default:
            if bottom > 4 { side = .maxY }
            else if left > 4 || (right <= 4 && dx < min(dy, rx, 100)) { side = .maxX }
            else if right > 4 || rx < min(dy, dx, 100) { side = .minX }
            else { side = .maxY }
        }

        // Reopening from a launcher away from the Dock uses the edge midpoint.
        let sideY = min(max(pointer.y, visible.minY + 20), visible.maxY - 20)
        if side == .maxX {
            let x = left <= 4 ? screen.minX + 80 : visible.minX
            return (NSPoint(x: x + 3, y: dx < left + 100 ? sideY : visible.midY), .maxX)
        }
        if side == .minX {
            let x = right <= 4 ? screen.maxX - 80 : visible.maxX
            return (NSPoint(x: x - 3, y: rx < right + 100 ? sideY : visible.midY), .minX)
        }
        let x = dy < bottom + 120 ? min(max(pointer.x, visible.minX + 20), visible.maxX - 20) : visible.midX
        let y = bottom <= 4 ? screen.minY + 96 : visible.minY
        return (NSPoint(x: x, y: y + 3), .maxY)
    }
}
