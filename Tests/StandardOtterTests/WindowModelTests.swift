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
        state.workingDirectory = "/tmp"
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
        XCTAssertEqual(decoded.workingDirectory, state.workingDirectory)
    }

    func testSessionCodecHandlesMissingOptionalDirectoryAndInvalidData() throws {
        let encoded = try SessionCodec.encode([SavedWindow()])
        var windows = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [[String: Any]])
        windows[0].removeValue(forKey: "workingDirectory")
        let data = try JSONSerialization.data(withJSONObject: windows)
        XCTAssertNotNil(SessionCodec.decode(data))
        XCTAssertNil(SessionCodec.decode(Data("not a session".utf8)))
    }

    func testWindowStateRejectsOldCompletionsAndDelayedStarts() {
        let initial = WindowState(saved: SavedWindow(), environmentReady: true)
        let first = initial.requesting()
        let second = first.requesting()
        let result = RunResult(stdout: "old", stderr: "", status: "OK", failed: false)
        XCTAssertNil(second.starting(first.generation, directory: "/tmp"))
        XCTAssertNil(second.finishing(first.generation, result: result))
        XCTAssertTrue(second.waiting)
        XCTAssertEqual(second.finishing(second.generation, result: result)?.waiting, false)
        XCTAssertNil(second.stopping().finishing(second.generation, result: result))
    }

    func testWindowStateQueuesOriginalRequestsAsValues() throws {
        var saved = SavedWindow()
        saved.command = "first"
        let initial = WindowState(saved: saved, environmentReady: false).requesting()
        let queued = try XCTUnwrap(initial.starting(initial.generation, directory: "/tmp")).0
        var edited = queued.saved
        edited.command = "second"
        let changed = queued.replacingSaved(edited)
        let requested = changed.requesting()
        let queuedAgain = try XCTUnwrap(requested.starting(requested.generation, directory: "/tmp")).0
        let (ready, requests) = try XCTUnwrap(queuedAgain.settingEnvironment(usedFallback: false))
        XCTAssertEqual(requests.map(\.command), ["first", "second"])
        XCTAssertTrue(ready.pendingRuns.isEmpty)
        XCTAssertFalse(initial.environmentReady)
        XCTAssertEqual(initial.saved.command, "first")
    }

    func testWorkingDirectoryResolution() {
        XCTAssertEqual(WorkingDirectory.resolve(nil, home: "/Users/example"), "/Users/example")
        XCTAssertEqual(WorkingDirectory.resolve("", home: "/Users/example"), "/Users/example")
        XCTAssertEqual(WorkingDirectory.resolve("~", home: "/Users/example"), "/Users/example")
        XCTAssertEqual(WorkingDirectory.resolve("~/work", home: "/Users/example"), "/Users/example/work")
        XCTAssertEqual(WorkingDirectory.resolve("projects/../work", home: "/Users/example"), "/Users/example/work")
        XCTAssertEqual(WorkingDirectory.resolve("/tmp/one/../two", home: "/Users/example"), "/tmp/two")
    }

    func testRunWaitsForEnvironment() async throws {
        var state = SavedWindow()
        state.command = "/bin/cat"
        state.input = "hello"
        let model = WindowModel(state: state, environment: nil)
        model.runNow()
        XCTAssertTrue(model.waiting)
        XCTAssertEqual(model.state.stdout, "")
        model.setEnvironment(ProcessInfo.processInfo.environment)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(model.state.stdout, "hello")
        XCTAssertFalse(model.waiting)
        model.stop()
    }

    func testQueuedRunsKeepTheirOriginalCommands() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        var state = SavedWindow()
        state.command = "/bin/sh -c \"printf first > '\(marker.path)'\""
        let model = WindowModel(state: state, environment: nil)
        model.runNow()
        model.state.command = "/usr/bin/printf latest"
        model.runNow()
        model.setEnvironment(ProcessInfo.processInfo.environment)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(model.state.stdout, "latest")
        XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "first")
        model.stop()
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
