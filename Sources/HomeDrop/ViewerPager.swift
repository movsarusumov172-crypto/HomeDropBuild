import SwiftUI
import UIKit

// Сравнение по count и index: SwiftUI пропускает updateUIViewController,
// пока страницы не меняются, — drag-жест закрытия не пересоздаёт rootView
// каждой страницы на каждом движении пальца.
extension ViewerPager: Equatable {
    static func == (lhs: ViewerPager, rhs: ViewerPager) -> Bool {
        lhs.count == rhs.count && lhs.index == rhs.index
    }
}

// The controller keeps its absolute index throughout a swipe, even when the
// neighbouring controllers are created or released by UIKit.
@MainActor
final class ViewerPage<Content: View>: UIHostingController<Content> {
    let position: Int

    init(position: Int, content: Content) {
        self.position = position
        super.init(rootView: content)
        view.backgroundColor = .black
    }

    @available(*, unavailable)
    required dynamic init?(coder: NSCoder) { return nil }
}

struct ViewerPager<Content: View>: UIViewControllerRepresentable {
    let count: Int
    @Binding var index: Int
    @ViewBuilder let content: (Int) -> Content

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(
            transitionStyle: .scroll, navigationOrientation: .horizontal
        )
        controller.view.backgroundColor = .black
        // Пан горизонтального свайпа не должен отменять касания на страницах:
        // иначе вертикальный свайп «закрыть» обрывается на первых пикселях жеста.
        (controller.view as? UIScrollView)?.panGestureRecognizer.cancelsTouchesInView = false
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        context.coordinator.update(controller, from: self)
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.update(controller, from: self)
    }

    static func dismantleUIViewController(
        _ controller: UIPageViewController, coordinator: Coordinator
    ) {
        controller.delegate = nil
        controller.dataSource = nil
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource,
                             UIPageViewControllerDelegate {
        private var pager: ViewerPager
        private var transitionStart: Int?

        init(_ pager: ViewerPager) { self.pager = pager }

        private func page(at position: Int) -> ViewerPage<Content>? {
            guard (0..<pager.count).contains(position) else { return nil }
            return ViewerPage(position: position, content: pager.content(position))
        }

        func update(_ controller: UIPageViewController, from next: ViewerPager) {
            pager = next
            guard transitionStart == nil else { return }
            let visible = controller.viewControllers?.first as? ViewerPage<Content>
            if let visible, visible.position == next.index {
                visible.rootView = next.content(visible.position)
                return
            }
            guard let target = page(at: next.index) else { return }
            let forward = next.index > (visible?.position ?? -1)
            controller.setViewControllers(
                [target], direction: forward ? .forward : .reverse, animated: false
            )
        }

        func pageViewController(
            _ controller: UIPageViewController, viewControllerBefore current: UIViewController
        ) -> UIViewController? {
            guard let page = current as? ViewerPage<Content> else { return nil }
            return self.page(at: page.position - 1)
        }

        func pageViewController(
            _ controller: UIPageViewController, viewControllerAfter current: UIViewController
        ) -> UIViewController? {
            guard let page = current as? ViewerPage<Content> else { return nil }
            return self.page(at: page.position + 1)
        }

        func pageViewController(
            _ controller: UIPageViewController, willTransitionTo pending: [UIViewController]
        ) {
            transitionStart = pager.index
            // A cached neighbour may still have the settings from its last visit.
            for case let page as ViewerPage<Content> in pending {
                page.rootView = pager.content(page.position)
            }
        }

        func pageViewController(
            _ controller: UIPageViewController, didFinishAnimating finished: Bool,
            previousViewControllers previous: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard let start = transitionStart else { return }
            transitionStart = nil
            let visible = controller.viewControllers?.first as? ViewerPage<Content>
            // A filmstrip choice made during the gesture takes precedence.
            if completed, pager.index == start, let visible,
               abs(visible.position - start) == 1 {
                pager.index = visible.position
                // SwiftUI publishes the binding on the next update. Reading it back here
                // could still yield the old index and send UIKit back to the previous photo.
                return
            }
            update(controller, from: pager)
        }
    }
}
