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

    func show(_ popover: NSPopover) {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main,
              let view = panel.contentView else { return }
        let (point, edge) = Self.position(screen: screen.frame, visible: screen.visibleFrame, pointer: pointer)
        panel.setFrameOrigin(NSPoint(x: point.x - 1, y: point.y - 1))
        panel.orderFront(nil)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: edge)
        if !popover.isShown { hide() }
    }

    func hide() {
        panel.orderOut(nil)
    }

    static func position(screen: NSRect, visible: NSRect, pointer: NSPoint) -> (NSPoint, NSRectEdge) {
        let left = visible.minX - screen.minX
        let right = screen.maxX - visible.maxX
        let bottom = visible.minY - screen.minY
        let collapsed = max(left, right, bottom) <= 4
        let dx = pointer.x - screen.minX
        let rx = screen.maxX - pointer.x
        let dy = pointer.y - screen.minY

        // For an auto-hidden Dock, infer the revealed edge from the click.
        // Reopening from a launcher away from the Dock uses the edge midpoint.
        let sideY = min(max(pointer.y, visible.minY + 20), visible.maxY - 20)
        if left > 4 || (collapsed && dx < min(dy, rx, 100)) {
            let x = collapsed ? screen.minX + 80 : visible.minX
            return (NSPoint(x: x + 3, y: dx < left + 100 ? sideY : visible.midY), .maxX)
        }
        if right > 4 || (collapsed && rx < min(dy, dx, 100)) {
            let x = collapsed ? screen.maxX - 80 : visible.maxX
            return (NSPoint(x: x - 3, y: rx < right + 100 ? sideY : visible.midY), .minX)
        }
        let x = dy < bottom + 120 ? pointer.x : visible.midX
        let y = collapsed ? screen.minY + 96 : visible.minY
        return (NSPoint(x: x, y: y + 3), .maxY)
    }
}
