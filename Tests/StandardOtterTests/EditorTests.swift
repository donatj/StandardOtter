import AppKit
import SwiftUI
import CodeEditorView
import XCTest
@testable import StandardOtter

@MainActor
final class EditorTests: XCTestCase {
    func testNewlineKeepsEditorPosition() async throws {
        for keyCode: UInt16 in [36, 76] {
            try await checkNewlineKeepsEditorPosition(keyCode: keyCode)
        }
    }

    private func checkNewlineKeepsEditorPosition(keyCode: UInt16) async throws {
        _ = NSApplication.shared
        let model = WindowModel(state: SavedWindow(), environment: ProcessInfo.processInfo.environment)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ContentView(model: model))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let editor = findEditor(in: host) else { return XCTFail("Editor not found") }
        window.makeFirstResponder(editor)
        let originalX = editor.convert(editor.textContainerOrigin, to: host).x
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: "\r",
                                           charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: keyCode) else { return XCTFail("No event") }
        NSApp.sendEvent(event)
        try await Task.sleep(nanoseconds: 300_000_000)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.string, "\n")
        XCTAssertEqual(model.state.input, "\n")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 0))
        XCTAssertEqual(editor.convert(editor.textContainerOrigin, to: host).x, originalX, accuracy: 1)
        XCTAssertTrue(editor.undoManager?.canUndo == true)
        editor.undoManager?.undo()
        XCTAssertEqual(editor.string, "")
        editor.undoManager?.redo()
        XCTAssertEqual(editor.string, "\n")
        NSApp.sendEvent(event)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(editor.string, "\n\n")
        XCTAssertEqual(editor.convert(editor.textContainerOrigin, to: host).x, originalX, accuracy: 1)
        model.stop()
        window.close()
    }

    func testShiftRightIndentsSelectedLines() async throws {
        _ = NSApplication.shared
        var state = SavedWindow()
        state.input = "first\nsecond"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ContentView(model: model))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let editor = findEditor(in: host) else { return XCTFail("Editor not found") }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 0, length: (state.input as NSString).length))
        XCTAssertTrue(NSApp.sendAction(#selector(CodeEditorActions.shiftRight(_:)), to: editor, from: nil))
        XCTAssertEqual(editor.string, "\tfirst\n\tsecond")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(model.state.input, "\tfirst\n\tsecond")
        model.stop()
        window.close()
    }

    func testTabReplacesSelectedLinesWithLiteralTab() async throws {
        _ = NSApplication.shared
        var state = SavedWindow()
        state.input = "first\nsecond"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ContentView(model: model))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let editor = findEditor(in: host) else { return XCTFail("Editor not found") }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 0, length: (state.input as NSString).length))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                                           isARepeat: false, keyCode: 48) else { return XCTFail("No event") }
        NSApp.sendEvent(event)
        XCTAssertEqual(editor.string, "\t")
        model.stop()
        window.close()
    }

    func testTabInsertsLiteralTabAtCursor() async throws {
        _ = NSApplication.shared
        var state = SavedWindow()
        state.input = "first"
        let model = WindowModel(state: state, environment: ProcessInfo.processInfo.environment)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ContentView(model: model))
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let editor = findEditor(in: host) else { return XCTFail("Editor not found") }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: 5, length: 0))
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                                           isARepeat: false, keyCode: 48) else { return XCTFail("No event") }
        editor.keyDown(with: event)
        XCTAssertEqual(editor.string, "first\t")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(model.state.input, "first\t")
        model.stop()
        window.close()
    }

    private func findEditor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.isEditable { return text }
        for child in view.subviews { if let found = findEditor(in: child) { return found } }
        return nil
    }
}
