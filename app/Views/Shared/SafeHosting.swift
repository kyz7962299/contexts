import AppKit
import SwiftUI

/// `NSHostingView` subclass that prevents synchronous `needsUpdateConstraints`
/// and `invalidateIntrinsicContentSize` invalidations during an active AppKit
/// `NSDisplayCycle` (which throw `_postWindowNeedsUpdateConstraints` /
/// `_postWindowNeedsLayout` on macOS 27 when triggered inside `windowDidLayout()`
/// or `updateConstraints()`).
@MainActor
final class SafeHostingView<Content: View>: NSHostingView<Content> {
    private var isInsideUpdateConstraints = false
    private var isInsideLayout = false
    private var isApplyingDeferredConstraints = false
    private var deferredNeedsUpdateConstraints = false

    required init(rootView: Content) {
        super.init(rootView: rootView)
        wantsLayer = true
    }

    @available(*, unavailable)
    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var needsUpdateConstraints: Bool {
        get { super.needsUpdateConstraints }
        set {
            if !newValue {
                super.needsUpdateConstraints = false
                return
            }
            if window == nil || isApplyingDeferredConstraints {
                super.needsUpdateConstraints = true
                return
            }
            // Any constraints invalidation while mounted in a window (including inside
            // NSDisplayCycle layout, windowDidLayout, or display passes) is coalesced onto
            // the top of the next main runloop turn.
            if !deferredNeedsUpdateConstraints {
                deferredNeedsUpdateConstraints = true
                DispatchQueue.main.async { [weak self] in
                    self?.applyDeferredNeedsUpdateConstraints()
                }
            }
        }
    }

    private func applyDeferredNeedsUpdateConstraints() {
        deferredNeedsUpdateConstraints = false
        guard window != nil, !isHidden, !isInsideUpdateConstraints, !isInsideLayout else {
            return
        }
        isApplyingDeferredConstraints = true
        defer { isApplyingDeferredConstraints = false }
        super.needsUpdateConstraints = true
    }

    override func invalidateIntrinsicContentSize() {
        if isInsideUpdateConstraints || isInsideLayout {
            return
        }
        super.invalidateIntrinsicContentSize()
    }

    override func updateConstraints() {
        isInsideUpdateConstraints = true
        defer { isInsideUpdateConstraints = false }
        super.updateConstraints()
    }

    override func layout() {
        isInsideLayout = true
        defer { isInsideLayout = false }
        super.layout()
    }
}

/// Pure AppKit `NSViewController` hosting a `SafeHostingView` with `sizingOptions = []`,
/// preventing SwiftUI from installing window size extrema constraints on `NSPopover`,
/// `NSPanel`, or `NSWindow`.
@MainActor
final class SafeHostingController<Content: View>: NSViewController {
    let hostingView: SafeHostingView<Content>

    var rootView: Content {
        get { hostingView.rootView }
        set { hostingView.rootView = newValue }
    }

    init(rootView: Content) {
        let hv = SafeHostingView(rootView: rootView)
        hv.wantsLayer = true
        hv.sizingOptions = []
        hv.translatesAutoresizingMaskIntoConstraints = true
        hv.autoresizingMask = [.width, .height]
        self.hostingView = hv
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        self.view = hostingView
    }

    func sizeThatFits(in proposedSize: NSSize) -> NSSize {
        let probe = NSHostingController(rootView: hostingView.rootView)
        probe.sizingOptions = []
        return probe.sizeThatFits(in: proposedSize)
    }
}
