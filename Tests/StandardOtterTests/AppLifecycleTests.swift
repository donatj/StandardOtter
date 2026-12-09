import AppKit
import SwiftUI
import XCTest
@testable import StandardOtter

@MainActor
final class AppLifecycleTests: XCTestCase {
    func testRestoresWindowsBeforeShellIsReadyAndSavesTheirOrder() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try "sleep 1\nexport OTTER_LIFECYCLE=ready\n".write(to: root.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let url = root.appendingPathComponent("session.json")
        var first = SavedWindow()
        first.input = "first"
        first.command = "/usr/bin/printenv OTTER_LIFECYCLE"
        first.stdout = "old output"
        var second = SavedWindow()
        second.input = "second"
        try SessionCodec.encode([first, second]).write(to: url)
        let shell = ShellEnvironment(initial: ["HOME": root.path, "PATH": "/usr/bin:/bin"], shell: "/bin/zsh")
        let delegate = AppDelegate(sessionURL: url, shellEnvironment: shell)
        defer {
            _ = delegate.applicationShouldTerminate(NSApp)
            for window in NSApp.windows where window.delegate === delegate { window.close() }
        }
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        delegate.newWindow()
        var windows: [NSWindow] = []
        for _ in 0..<50 {
            windows = NSApp.windows.filter { $0.delegate === delegate }
            if windows.count == 3 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(windows.count, 3)
        let firstWindow = try XCTUnwrap(windows.first {
            ($0.contentView as? NSHostingView<ContentView>)?.rootView.model.state.id == first.id
        })
        let model = try XCTUnwrap((firstWindow.contentView as? NSHostingView<ContentView>)?.rootView.model)
        XCTAssertEqual(model.state.stdout, "old output")
        model.runNow()
        XCTAssertTrue(model.waiting)
        XCTAssertEqual(model.state.stdout, "old output")
        for _ in 0..<100 where model.waiting { try await Task.sleep(nanoseconds: 30_000_000) }
        XCTAssertEqual(model.state.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "ready")
        firstWindow.makeKeyAndOrderFront(nil)
        try await Task.sleep(nanoseconds: 100_000_000)
        delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: firstWindow))
        _ = delegate.applicationShouldTerminate(NSApp)
        let saved = try XCTUnwrap(SessionCodec.decode(Data(contentsOf: url)))
        XCTAssertEqual(saved.count, 3)
        XCTAssertEqual(saved.last?.id, first.id)
        XCTAssertEqual(saved.last?.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "ready")
    }
}
