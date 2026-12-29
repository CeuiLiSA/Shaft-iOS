import SwiftUI
import UIKit

/// Restores the left-edge swipe-back (interactive pop) gesture on pushed pages.
///
/// The immersive detail/profile pages hide the system navigation bar
/// (`.toolbar(.hidden, for: .navigationBar)`) — our iOS 26 Liquid Glass
/// glass-band workaround. UIKit ties `interactivePopGestureRecognizer` to the
/// bar, so hiding it kills the edge-swipe-back. This drops an invisible probe
/// view controller into the SwiftUI hierarchy, walks up to the host
/// `UINavigationController`, and re-enables the gesture.
///
/// The delegate is a single shared singleton, NOT a per-page object. A gesture
/// recognizer holds its `delegate` *weakly*, so a per-page delegate dies the
/// moment that page (and its probe) is popped — which silently broke swipe-back
/// on the page you returned to (A→B→C, pop C→B, then B couldn't swipe to A).
/// The singleton never deallocates, so the recognizer's delegate stays valid
/// across every push and pop; it resolves the relevant nav stack from the
/// gesture so the same instance serves all three tab stacks.
///
/// Applied once in `RouteHost` so every pushed destination gets it; it's inert
/// (matches default behaviour) on pages that still show the bar.
struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { Probe() }
    func updateUIViewController(_ vc: UIViewController, context: Context) {
        (vc as? Probe)?.reassert()
    }

    /// Invisible, non-interactive child VC used only to reach the nav controller.
    final class Probe: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            reassert()
        }
        // Re-assert when the page reappears (e.g. after popping a child) so the
        // gesture is live again even though the delegate already persists.
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            reassert()
        }
        func reassert() {
            DispatchQueue.main.async { [weak self] in
                guard let recognizer = self?.navigationController?.interactivePopGestureRecognizer
                else { return }
                recognizer.isEnabled = true
                recognizer.delegate = SwipeBackGestureDelegate.shared
            }
        }
    }
}

/// One persistent delegate for every nav stack's pop recognizer. Resolves the
/// owning `UINavigationController` from the gesture and only lets the pop begin
/// when there's a screen to go back to (so the root can't start a stuck no-op
/// drag). Also restores screen-edge precedence over descendant pan/scroll/paging
/// recognizers so horizontal pagers (`TabView(.page)`, rails, etc.) never steal
/// the system leading-edge swipe-back gesture.
final class SwipeBackGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackGestureDelegate()

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let nav = navigationController(for: gesture) else { return false }
        return canPop(in: nav)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let nav = navigationController(for: gestureRecognizer),
              gestureRecognizer === nav.interactivePopGestureRecognizer,
              canPop(in: nav)
        else { return false }

        // Only govern descendant gestures inside this navigation stack — never
        // interfere with sibling recognizers on `nav.view` itself (e.g. iOS 26's
        // `interactiveContentPopGestureRecognizer`).
        guard let otherView = otherGestureRecognizer.view,
              otherView !== nav.view,
              otherView.isDescendant(of: nav.view)
        else { return false }

        if otherGestureRecognizer is UIScreenEdgePanGestureRecognizer {
            return false
        }

        // Descendant scroll views (including SwiftUI `TabView(.page)`'s
        // `PagingCollectionView` pan + paging-swipe recognizers) and pan/swipe
        // gestures must wait for the leading-edge pop recognizer to fail first.
        // Taps, buttons, and long presses are excluded so left-edge controls
        // and context menus remain instant.
        if otherGestureRecognizer is UIPanGestureRecognizer
            || otherGestureRecognizer is UISwipeGestureRecognizer {
            return true
        }
        if otherView is UIScrollView,
           NSStringFromClass(type(of: otherGestureRecognizer)).contains("PagingSwipe") {
            return true
        }
        return false
    }

    private func navigationController(for gesture: UIGestureRecognizer) -> UINavigationController? {
        var responder: UIResponder? = gesture.view
        while let current = responder {
            if let nav = current as? UINavigationController {
                return nav
            }
            responder = current.next
        }
        return nil
    }

    private func canPop(in nav: UINavigationController) -> Bool {
        nav.viewControllers.count > 1
            && nav.topViewController?.isModalInPresentation != true
            && nav.transitionCoordinator == nil
    }
}
