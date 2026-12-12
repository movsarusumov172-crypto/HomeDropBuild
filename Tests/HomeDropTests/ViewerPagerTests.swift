import SwiftUI
import XCTest
@testable import HomeDrop

@MainActor
final class ViewerPagerTests: XCTestCase {
    private var index = 8_000
    private let count = 17_000
    private lazy var controller = UIPageViewController(
        transitionStyle: .scroll, navigationOrientation: .horizontal
    )
    private var pager: ViewerPager<Text> {
        ViewerPager(
            count: count,
            index: Binding(get: { self.index }, set: { self.index = $0 })
        ) { Text(String($0)) }
    }

    private func visiblePage() throws -> ViewerPage<Text> {
        try XCTUnwrap(controller.viewControllers?.first as? ViewerPage<Text>)
    }

    func testDismissGestureRejectsSidewaysSwipesBeforePagingStarts() throws {
        var viewer = pager
        viewer.onPull = { _, _ in XCTFail("No pull expected during setup") }
        let coordinator = viewer.makeCoordinator()
        controller.dataSource = coordinator
        coordinator.installPullGesture(on: controller)
        coordinator.update(controller, from: viewer)
        let pull = try XCTUnwrap(controller.view.gestureRecognizers?
            .compactMap { $0 as? UIPanGestureRecognizer }
            .first { $0.delegate === coordinator })
        XCTAssertEqual(pull.maximumNumberOfTouches, 1)
        XCTAssertFalse(ViewerPager<Text>.Coordinator.isDownward(CGPoint(x: -300, y: 40)))
        XCTAssertFalse(ViewerPager<Text>.Coordinator.isDownward(CGPoint(x: 300, y: 80)))
        XCTAssertFalse(ViewerPager<Text>.Coordinator.isDownward(CGPoint(x: 0, y: -300)))
        XCTAssertTrue(ViewerPager<Text>.Coordinator.isDownward(CGPoint(x: -40, y: 300)))
        let current = try visiblePage()
        XCTAssertNotNil(controller.dataSource?.pageViewController(
            controller, viewControllerBefore: current
        ))
        XCTAssertNotNil(controller.dataSource?.pageViewController(
            controller, viewControllerAfter: current
        ))
    }

    func testEverySwipeMovesExactlyOneFrameInBothDirections() throws {
        let coordinator = pager.makeCoordinator()
        coordinator.update(controller, from: pager)
        for step in [1, 1, -1, 1, -1, -1, -1, 1] {
            let start = index
            let previous = try visiblePage()
            let next: UIViewController?
            if step > 0 {
                next = coordinator.pageViewController(controller, viewControllerAfter: previous)
            } else {
                next = coordinator.pageViewController(controller, viewControllerBefore: previous)
            }
            let target = try XCTUnwrap(next)
            coordinator.pageViewController(controller, willTransitionTo: [target])
            controller.setViewControllers(
                [target], direction: step > 0 ? .forward : .reverse, animated: false
            )
            // A thumbnail or playback update during a swipe must not move the page.
            coordinator.update(controller, from: pager)
            XCTAssertEqual(index, start)
            XCTAssertTrue(try visiblePage() === target)
            coordinator.pageViewController(
                controller, didFinishAnimating: true,
                previousViewControllers: [previous], transitionCompleted: true
            )
            coordinator.update(controller, from: pager)
            XCTAssertEqual(index, start + step)
            XCTAssertEqual(try visiblePage().position, index)
            XCTAssertTrue(try visiblePage() === target)
        }
    }

    func testCancelledSwipeKeepsPhotoAndFilmstripCanOverridePendingSwipe() throws {
        let coordinator = pager.makeCoordinator()
        coordinator.update(controller, from: pager)
        let previous = try visiblePage()
        let next = try XCTUnwrap(
            coordinator.pageViewController(controller, viewControllerAfter: previous)
        )
        coordinator.pageViewController(controller, willTransitionTo: [next])
        coordinator.pageViewController(
            controller, didFinishAnimating: true,
            previousViewControllers: [previous], transitionCompleted: false
        )
        XCTAssertTrue(try visiblePage() === previous)
        XCTAssertEqual(index, 8_000)

        coordinator.pageViewController(controller, willTransitionTo: [next])
        index = 700
        coordinator.update(controller, from: pager)
        controller.setViewControllers([next], direction: .forward, animated: false)
        coordinator.pageViewController(
            controller, didFinishAnimating: true,
            previousViewControllers: [previous], transitionCompleted: true
        )
        XCTAssertEqual(index, 700)
        XCTAssertEqual(try visiblePage().position, 700)
    }

    func testEdgesDoNotWrap() throws {
        let coordinator = pager.makeCoordinator()
        index = 0
        coordinator.update(controller, from: pager)
        let first = try visiblePage()
        XCTAssertNil(coordinator.pageViewController(controller, viewControllerBefore: first))
        index = count - 1
        coordinator.update(controller, from: pager)
        let last = try visiblePage()
        XCTAssertNil(coordinator.pageViewController(controller, viewControllerAfter: last))
    }
}
