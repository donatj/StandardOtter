import XCTest
@testable import StandardOtter

final class ApplicationStateTests: XCTestCase {
    func testRestorationQueuesWindowsAndTerminationPreventsChanges() throws {
        let initial = ApplicationState()
        let (first, createFirst) = initial.requestingWindow()
        let (second, createSecond) = first.requestingWindow()
        XCTAssertFalse(createFirst)
        XCTAssertFalse(createSecond)
        XCTAssertTrue(initial.isRestoring)
        let (running, pending) = try XCTUnwrap(second.finishingRestoration())
        XCTAssertEqual(pending, 2)
        XCTAssertTrue(running.isRunning)
        XCTAssertTrue(running.requestingWindow().1)
        let (quitting, shouldSave) = try XCTUnwrap(running.beginningTermination())
        XCTAssertTrue(shouldSave)
        XCTAssertFalse(quitting.requestingWindow().1)
        XCTAssertNil(quitting.settingEnvironment(LoadedEnvironment(values: [:], usedFallback: false)))
        XCTAssertNil(quitting.beginningTermination())
        XCTAssertFalse(try XCTUnwrap(initial.beginningTermination()).1)
    }

    func testWindowOrderAndSaveDebounceAreValueTransitions() throws {
        let (running, _) = try XCTUnwrap(ApplicationState().finishingRestoration())
        let first = UUID()
        let second = UUID()
        let ordered = running.focusingWindow(first).focusingWindow(second).focusingWindow(first)
        XCTAssertEqual(ordered.windowOrder, [second, first])
        XCTAssertTrue(running.windowOrder.isEmpty)
        XCTAssertEqual(ordered.removingWindow(first).windowOrder, [second])
        let saveOne = try XCTUnwrap(ordered.schedulingSave())
        let saveTwo = try XCTUnwrap(saveOne.schedulingSave())
        XCTAssertFalse(saveTwo.shouldSave(generation: saveOne.saveGeneration))
        XCTAssertTrue(saveTwo.shouldSave(generation: saveTwo.saveGeneration))
        let (quitting, _) = try XCTUnwrap(saveTwo.beginningTermination())
        XCTAssertFalse(quitting.shouldSave(generation: saveTwo.saveGeneration))
    }
}
