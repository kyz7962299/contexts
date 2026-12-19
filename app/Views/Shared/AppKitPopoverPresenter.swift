import AppKit
import QuartzCore
import SwiftUI

private final class AppKitPopoverAnchorView: NSView {
    override var isFlipped: Bool { false }
}

private struct AppKitPopoverAnchorRepresentable<PopoverContent: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let width: CGFloat
    let initialHeight: CGFloat
    let interactiveDismissDisabled: Bool
    let anchorState: MenuBarState?
    let contentBuilder: (_ onIdealHeightChange: @escaping @MainActor (CGFloat) -> Void) -> PopoverContent

    func makeCoordinator() -> Coordinator {
        Coordinator(isPresented: $isPresented)
    }

    func makeNSView(context: Context) -> AppKitPopoverAnchorView {
        let view = AppKitPopoverAnchorView(frame: .zero)
        view.wantsLayer = true
        context.coordinator.attach(anchorView: view)
        return view
    }

    func updateNSView(_ nsView: AppKitPopoverAnchorView, context: Context) {
        context.coordinator.update(
            anchorView: nsView,
            isPresented: $isPresented,
            arrowEdge: arrowEdge,
            width: width,
            initialHeight: initialHeight,
            interactiveDismissDisabled: interactiveDismissDisabled,
            anchorState: anchorState,
            contentBuilder: contentBuilder
        )
    }

    static func dismantleNSView(_ nsView: AppKitPopoverAnchorView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        private var isPresentedBinding: Binding<Bool>
        private weak var anchorView: AppKitPopoverAnchorView?
        private var popover: NSPopover?
        private var hostingController: SafeHostingController<AnyView>?

        private var desiredPresented = false
        private var preferredEdge: NSRectEdge = .maxX
        private var width: CGFloat = 368
        private var currentHeight: CGFloat = 320
        private var interactiveDismissDisabled = false
        private weak var anchorState: MenuBarState?
        private var contentBuilder: ((@escaping @MainActor (CGFloat) -> Void) -> PopoverContent)?

        private var isSyncScheduled = false
        private var isTornDown = false
        private var presentRetryCount = 0
        private var pendingResizeWorkItem: DispatchWorkItem?

        init(isPresented: Binding<Bool>) {
            self.isPresentedBinding = isPresented
            super.init()
        }

        func attach(anchorView: AppKitPopoverAnchorView) {
            self.anchorView = anchorView
        }

        func update(
            anchorView: AppKitPopoverAnchorView,
            isPresented: Binding<Bool>,
            arrowEdge: Edge,
            width: CGFloat,
            initialHeight: CGFloat,
            interactiveDismissDisabled: Bool,
            anchorState: MenuBarState?,
            contentBuilder: @escaping (_ onIdealHeightChange: @escaping @MainActor (CGFloat) -> Void) -> PopoverContent
        ) {
            guard !isTornDown else { return }
            self.anchorView = anchorView
            self.isPresentedBinding = isPresented
            self.desiredPresented = isPresented.wrappedValue
            self.preferredEdge = Self.nsRectEdge(for: arrowEdge)
            self.width = width
            if self.popover == nil {
                self.currentHeight = min(max(ceil(initialHeight), 100), 560)
            }
            self.interactiveDismissDisabled = interactiveDismissDisabled
            self.anchorState = anchorState
            self.contentBuilder = contentBuilder

            scheduleSync()
        }

        private func scheduleSync() {
            guard !isSyncScheduled, !isTornDown else { return }
            isSyncScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isSyncScheduled = false
                self.performSync()
            }
        }

        private func makeRootView() -> AnyView? {
            guard let contentBuilder else { return nil }
            let view = contentBuilder { [weak self] idealH in
                self?.scheduleResize(to: idealH)
            }
            return AnyView(view)
        }

        private func performSync() {
            guard !isTornDown else { return }

            if desiredPresented {
                guard let anchorView,
                      let window = anchorView.window,
                      window.isVisible
                else {
                    presentRetryCount = 0
                    return
                }
                guard anchorView.bounds.width > 0.5,
                      anchorView.bounds.height > 0.5,
                      let root = makeRootView()
                else {
                    if presentRetryCount < 4 {
                        presentRetryCount += 1
                        scheduleSync()
                    }
                    return
                }
                presentRetryCount = 0

                if let existingPopover = popover, existingPopover.isShown {
                    existingPopover.behavior = interactiveDismissDisabled ? .applicationDefined : .transient
                    hostingController?.hostingView.sizingOptions = []
                    hostingController?.rootView = root
                    return
                }

                let host = SafeHostingController(rootView: root)
                host.hostingView.sizingOptions = []
                host.view.wantsLayer = true
                host.view.layer?.backgroundColor = .clear

                let pop = NSPopover()
                pop.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                pop.behavior = interactiveDismissDisabled ? .applicationDefined : .transient
                pop.delegate = self
                pop.contentSize = NSSize(width: width, height: currentHeight)
                pop.contentViewController = host

                self.popover = pop
                self.hostingController = host

                show(pop, at: anchorView, in: window)
                guard pop.isShown else {
                    finishDismissal()
                    return
                }
                if NSApp.isActive {
                    pop.contentViewController?.view.window?.makeKey()
                }
                updateSecondaryAnchorAsync(hostView: host.view)
            } else {
                closePopoverIfShown()
            }
        }

        private func show(_ pop: NSPopover, at anchor: NSView, in window: NSWindow) {
            let visible = anchor.visibleRect.intersection(anchor.bounds)
            let parent = anchorState?.presentationEdge ?? .minY
            if let root = window.contentView, let screen = window.screen {
                let left = window.frame.minX - screen.visibleFrame.minX
                let right = screen.visibleFrame.maxX - window.frame.maxX
                // A card can be deep inside the panel, or scrolled out of
                // sight when invoked from the toolbar. Use the panel edge
                // at the card's height so neither window covers the other.
                if visible.isEmpty || (parent != .minY && max(left, right) >= width + 24) {
                    let edge: NSRectEdge = left > right ? .minX : .maxX
                    var strip = root.bounds
                    if !visible.isEmpty {
                        strip.origin.y = root.convert(visible, from: anchor).midY - 1
                        strip.size.height = 2
                    }
                    pop.show(relativeTo: strip, of: root, preferredEdge: edge)
                    return
                }
            }
            let inward = parent == .minY ? preferredEdge : parent
            pop.show(relativeTo: visible, of: anchor, preferredEdge: inward)
        }

        private func scheduleResize(to rawHeight: CGFloat) {
            guard !isTornDown else { return }
            let clamped = min(max(ceil(rawHeight), 100), 560)
            guard abs(clamped - currentHeight) >= 2.0 else { return }
            currentHeight = clamped

            pendingResizeWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isTornDown, let pop = self.popover else { return }
                let target = NSSize(width: self.width, height: self.currentHeight)
                if pop.isShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.20
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                        ctx.allowsImplicitAnimation = true
                        pop.contentSize = target
                    }
                } else {
                    pop.contentSize = target
                }
            }
            pendingResizeWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
        }

        private func updateSecondaryAnchorAsync(hostView: NSView?) {
            guard let anchorState else { return }
            DispatchQueue.main.async { [weak self, weak anchorState, weak hostView] in
                guard let self, !self.isTornDown, let anchorState else { return }
                if let hostView, self.popover?.isShown == true {
                    anchorState.activeSecondaryAnchorView = hostView
                }
            }
        }

        private func clearSecondaryAnchorAsync(matching hostView: NSView?) {
            guard let anchorState, let hostView else { return }
            DispatchQueue.main.async { [weak anchorState, weak hostView] in
                guard let anchorState, let hostView else { return }
                if anchorState.activeSecondaryAnchorView === hostView {
                    anchorState.activeSecondaryAnchorView = nil
                }
            }
        }

        private func closePopoverIfShown() {
            guard let pop = popover else { return }
            // A close animation can finish after the next presentation. The binding
            // already requested this close, so only user dismissals need a delegate.
            pop.delegate = nil
            clearSecondaryAnchorAsync(matching: hostingController?.view)
            popover = nil
            hostingController = nil
            if pop.isShown { pop.close() }
        }

        func teardown() {
            isTornDown = true
            pendingResizeWorkItem?.cancel()
            pendingResizeWorkItem = nil
            desiredPresented = false
            contentBuilder = nil
            closePopoverIfShown()
            anchorView = nil
        }

        func popoverShouldClose(_ popover: NSPopover) -> Bool {
            !interactiveDismissDisabled
        }

        func popoverDidShow(_ notification: Notification) {
            updateSecondaryAnchorAsync(hostView: hostingController?.view)
        }

        func popoverDidClose(_ notification: Notification) {
            finishDismissal()
        }

        private func finishDismissal() {
            clearSecondaryAnchorAsync(matching: hostingController?.view)
            popover = nil
            hostingController = nil
            desiredPresented = false
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown, self.popover == nil else { return }
                if self.isPresentedBinding.wrappedValue {
                    self.isPresentedBinding.wrappedValue = false
                }
            }
        }

        private static func nsRectEdge(for edge: Edge) -> NSRectEdge {
            switch edge {
            case .trailing: .maxX
            case .leading: .minX
            case .top, .bottom: .minY
            }
        }
    }
}

private struct AppKitPopoverModifier<PopoverContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let arrowEdge: Edge
    let width: CGFloat
    let initialHeight: CGFloat
    let interactiveDismissDisabled: Bool
    let anchorState: MenuBarState?
    let contentBuilder: (_ onIdealHeightChange: @escaping @MainActor (CGFloat) -> Void) -> PopoverContent

    func body(content: Content) -> some View {
        content.background {
            AppKitPopoverAnchorRepresentable(
                isPresented: $isPresented,
                arrowEdge: arrowEdge,
                width: width,
                initialHeight: initialHeight,
                interactiveDismissDisabled: interactiveDismissDisabled,
                anchorState: anchorState,
                contentBuilder: contentBuilder
            )
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func appKitPopover<PopoverContent: View>(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .trailing,
        width: CGFloat,
        initialHeight: CGFloat,
        interactiveDismissDisabled: Bool = false,
        anchorState: MenuBarState? = nil,
        @ViewBuilder content: @escaping (_ onIdealHeightChange: @escaping @MainActor (CGFloat) -> Void) -> PopoverContent
    ) -> some View {
        modifier(
            AppKitPopoverModifier(
                isPresented: isPresented,
                arrowEdge: arrowEdge,
                width: width,
                initialHeight: initialHeight,
                interactiveDismissDisabled: interactiveDismissDisabled,
                anchorState: anchorState,
                contentBuilder: content
            )
        )
    }
}
