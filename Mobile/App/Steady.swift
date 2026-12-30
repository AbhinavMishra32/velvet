import SwiftUI

/// A swipe back that is let go again leaves the page before's bar on this one, which on Home is none at all, and sometimes the page a little too low. When this page is the one that stays, it takes its own bar and its own place again.
struct Steady: UIViewControllerRepresentable { let bar: Bool
    final class Guard: UIViewController { var bar = true
        override func viewDidAppear(_ a: Bool) { super.viewDidAppear(a); heal(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.heal() }
            if Bench.e["STUCK"] != nil, !Self.tried { Self.tried = true; Task { try? await Task.sleep(for: .seconds(3)); guard let n = navigationController else { return print("STUCK no navigation") }; n.setNavigationBarHidden(true, animated: false); print("STUCK hidden", n.isNavigationBarHidden); try? await Task.sleep(for: .seconds(1)); beginAppearanceTransition(false, animated: false); beginAppearanceTransition(true, animated: false); endAppearanceTransition(); try? await Task.sleep(for: .seconds(1)); print("STUCK after", n.isNavigationBarHidden) } } }
        private static var tried = false
        func heal() { guard let n = navigationController, n.transitionCoordinator == nil, viewIfLoaded?.window != nil else { return }
            if bar, n.isNavigationBarHidden { n.setNavigationBarHidden(false, animated: true) }
            if let s = Self.scroll(n.topViewController?.view), !s.isTracking, !s.isDecelerating, s.contentOffset.y < -s.adjustedContentInset.top - 0.5 { s.setContentOffset(CGPoint(x: s.contentOffset.x, y: -s.adjustedContentInset.top), animated: true) } }
        /// The page's own scroll view is the first tall one from the outside in.
        private static func scroll(_ v: UIView?) -> UIScrollView? { guard let v else { return nil }; if let s = v as? UIScrollView, s.bounds.height > 400 { return s }; for x in v.subviews { if let s = scroll(x) { return s } }; return nil }
    }
    func makeUIViewController(context: Context) -> Guard { let g = Guard(); g.view.isUserInteractionEnabled = false; g.view.backgroundColor = .clear; g.bar = bar; return g }
    func updateUIViewController(_ g: Guard, context: Context) { g.bar = bar }
}
