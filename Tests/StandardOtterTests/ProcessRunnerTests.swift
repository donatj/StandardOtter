import XCTest
@testable import StandardOtter

final class ProcessRunnerTests: XCTestCase {
    func testLargeInputAndBothOutputStreams() {
        let done = expectation(description: "command finished")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        let input = String(repeating: "hello world\n", count: 20_000)
        runner.run(command: "/bin/sh -c 'cat; printf problem >&2; exit 7'", input: input) { result in
            XCTAssertEqual(result.stdout, input)
            XCTAssertEqual(result.stderr, "problem")
            XCTAssertEqual(result.status, "Exit Code: 7")
            XCTAssertTrue(result.failed)
            done.fulfill()
        }
        wait(for: [done], timeout: 8)
    }

    func testBlankCommandUsesCat() {
        let done = expectation(description: "cat finished")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "", input: "snow 🦦\n") { result in
            XCTAssertEqual(result.stdout, "snow 🦦\n")
            XCTAssertEqual(result.status, "OK")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testMissingCommandReportsAnError() {
        let done = expectation(description: "missing command")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "standard-otter-command-that-does-not-exist", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Command not found"))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testStoppingARunStopsItsProcessGroup() {
        let done = expectation(description: "stopped")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c 'sleep 30 & wait'", input: "") { result in
            XCTAssertTrue(result.failed)
            done.fulfill()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { runner.stopAll() }
        wait(for: [done], timeout: 3)
    }

    func testTimeoutStopsProcessGroup() {
        let done = expectation(description: "timeout")
        let runner = ProcessRunner(environment: ProcessInfo.processInfo.environment)
        runner.run(command: "/bin/sh -c 'sleep 30 & wait'", input: "") { result in
            XCTAssertTrue(result.failed)
            XCTAssertTrue(result.stderr.contains("Timeout"))
            done.fulfill()
        }
        wait(for: [done], timeout: 8)
    }
}
