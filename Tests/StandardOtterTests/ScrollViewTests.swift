import AppKit
import SwiftUI
import XCTest
@testable import StandardOtter

@MainActor
final class ScrollViewTests: XCTestCase {
    func testScrollbarsFollowContentSize() async throws {
        _ = NSApplication.shared
        var state = SavedWindow()
        state.input = "short"
        state.stdout = "short"
        state.stderr = "short"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { model.stop(); window.close() }
        let host = NSHostingView(rootView: ContentView(model: model))
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 400_000_000)

        let scrolls = findScrollViews(in: host)
        let editor = try XCTUnwrap(scrolls.first { ($0.documentView as? NSTextView)?.isEditable == true })
        let outputs = scrolls.filter { ($0.documentView as? NSTextView)?.isEditable == false }
        XCTAssertEqual(outputs.count, 2)
        for scroll in [editor] + outputs {
            XCTAssertTrue(scroll.autohidesScrollers)
            scroll.scrollerStyle = .legacy
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        for scroll in [editor] + outputs {
            XCTAssertEqual(scroll.verticalScroller?.isHidden, true)
        }
        XCTAssertEqual(editor.horizontalScroller?.isHidden, true)

        model.state.input = String(repeating: "editor line\n", count: 200)
        model.state.stdout = String(repeating: "output line\n", count: 200)
        model.state.stderr = String(repeating: "error line\n", count: 200)
        try await Task.sleep(nanoseconds: 500_000_000)
        host.layoutSubtreeIfNeeded()
        for scroll in [editor] + outputs {
            XCTAssertEqual(scroll.verticalScroller?.isHidden, false)
        }

        model.state.input = String(repeating: "long line ", count: 200)
        model.state.stdout = "short"
        model.state.stderr = "short"
        try await Task.sleep(nanoseconds: 500_000_000)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.horizontalScroller?.isHidden, false)
        XCTAssertEqual(editor.verticalScroller?.isHidden, true)
        for scroll in outputs { XCTAssertEqual(scroll.verticalScroller?.isHidden, true) }
    }

    private func findScrollViews(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView { return [scroll] }
        return view.subviews.flatMap { findScrollViews(in: $0) }
    }
}
