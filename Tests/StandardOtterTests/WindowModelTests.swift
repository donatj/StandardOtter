import XCTest
@testable import StandardOtter

@MainActor
final class WindowModelTests: XCTestCase {
    func testSessionRoundTrip() throws {
        var state = SavedWindow()
        state.input = "input\n"
        state.command = "cat"
        state.stdout = "output\n"
        state.stderr = "error\n"
        state.status = "Exit Code: 1"
        state.failed = true
        state.stopPrevious = true
        state.optionsVisible = true
        state.frame = "{{10, 20}, {800, 600}}"
        let decoded = try JSONDecoder().decode(SavedWindow.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.input, state.input)
        XCTAssertEqual(decoded.command, state.command)
        XCTAssertEqual(decoded.stdout, state.stdout)
        XCTAssertEqual(decoded.stderr, state.stderr)
        XCTAssertEqual(decoded.status, state.status)
        XCTAssertTrue(decoded.failed)
        XCTAssertTrue(decoded.stopPrevious)
        XCTAssertTrue(decoded.optionsVisible)
        XCTAssertEqual(decoded.frame, state.frame)
    }

    func testRestorationDoesNotRunAndCommandEditsDoNotRun() async throws {
        var state = SavedWindow()
        state.input = "existing input"
        state.command = "cat"
        state.stdout = "previous output"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        model.inputChanged(state.input)
        model.state.command = "printf unexpected"
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(model.state.stdout, "previous output")
        XCTAssertFalse(model.waiting)
        model.stop()
    }

    func testManualRunUsesCurrentCommandAndCancelsPendingRun() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        let model = WindowModel(state: SavedWindow(), environment: ProcessInfo.processInfo.environment)
        model.inputChanged("current input")
        model.state.command = "/bin/sh -c \"printf x >> '\(marker.path)'; cat\""
        model.runNow()
        model.state.command = "/usr/bin/printf wrong"
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(model.state.stdout, "current input")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "x")
        XCTAssertFalse(model.waiting)
        model.stop()
    }

    func testManualRunHonorsPreviousRunOption() async throws {
        for stopPrevious in [false, true] {
            let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: marker) }
            var state = SavedWindow()
            state.stopPrevious = stopPrevious
            state.command = "/bin/sh -c \"sleep 1; printf finished > '\(marker.path)'\""
            let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
            model.runNow()
            try await Task.sleep(nanoseconds: 200_000_000)
            model.state.command = "/usr/bin/printf latest"
            model.runNow()
            try await Task.sleep(nanoseconds: 1_300_000_000)
            XCTAssertEqual(model.state.stdout, "latest")
            XCTAssertEqual(FileManager.default.fileExists(atPath: marker.path), !stopPrevious)
            model.stop()
        }
    }

    func testOlderRunCannotReplaceNewOutput() async throws {
        var state = SavedWindow()
        state.command = "/bin/sh -c 'sleep 2; printf stale'"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        model.inputChanged("first")
        try await Task.sleep(nanoseconds: 900_000_000)
        model.state.command = "/usr/bin/printf fresh"
        model.inputChanged("second")
        try await Task.sleep(nanoseconds: 2_200_000_000)
        XCTAssertEqual(model.state.stdout, "fresh")
        XCTAssertEqual(model.state.status, "OK")
        XCTAssertFalse(model.waiting)
        model.stop()
    }
}
