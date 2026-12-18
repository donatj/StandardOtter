import AppKit
import SwiftUI
import CodeEditorView
import LanguageSupport

struct ContentView: View {
    @ObservedObject var model: WindowModel
    @State private var position = CodeEditor.Position()
    @State private var messages: Set<TextLocated<Message>> = []
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 1) {
                CodeEditor(text: Binding(get: { model.state.input }, set: { model.inputChanged($0) }),
                           position: $position, messages: $messages, language: .none)
                .environment(\.codeEditorTheme, scheme == .dark ? Theme.defaultDark : Theme.defaultLight)
                .environment(\.codeEditorLayoutConfiguration, .init(showMinimap: false, wrapText: false))
                .environment(\.codeEditorIndentationConfiguration, .init(preference: .preferTabs, tabWidth: 4, indentWidth: 4, tabKey: .insertsTab, indentOnReturn: false))
                .background(EditorKeyHandler())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 1) {
                    OutputView(text: model.state.stdout, failed: model.state.failed, waiting: model.waiting)
                    if !model.state.stderr.isEmpty {
                        OutputView(text: model.state.stderr, failed: model.state.failed, waiting: model.waiting)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                TextField("Command (defaults to cat)", text: Binding(get: { model.state.command }, set: { model.state.command = $0; model.changed?() }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                if model.environmentWarning {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .help("Could not load the login shell environment. Using the inherited environment.")
                        .accessibilityLabel("Could not load the login shell environment")
                }
                if !model.state.status.isEmpty {
                    Text(model.state.status).font(.caption).foregroundStyle(model.state.failed ? .red : .secondary)
                }
                Button { model.runNow() } label: {
                    Image(systemName: "play.fill")
                }
                .buttonStyle(.plain)
                .help("Run")
                .accessibilityLabel("Run")
                Button { model.state.optionsVisible.toggle(); model.changed?() } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .help("Run options")
                .accessibilityLabel("Run options")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor))
            if model.state.optionsVisible {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("When a new run starts:").font(.callout)
                        Picker("When a new run starts", selection: Binding(get: { model.state.stopPrevious }, set: { model.state.stopPrevious = $0; model.changed?() })) {
                            Text("Let previous runs finish").tag(false)
                            Text("Stop previous runs").tag(true)
                        }
                        .labelsHidden().fixedSize()
                        Spacer()
                    }
                    HStack {
                        Text("Working directory:").font(.callout)
                        TextField("Home directory", text: Binding(get: { model.state.workingDirectory ?? "" }, set: {
                            model.state.workingDirectory = $0.isEmpty ? nil : $0
                            model.changed?()
                        }))
                        .font(.system(size: 12, design: .monospaced))
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = false
                            panel.canChooseDirectories = true
                            panel.canCreateDirectories = false
                            if panel.runModal() == .OK, let directory = panel.url {
                                model.state.workingDirectory = directory.path
                                model.changed?()
                            }
                        }
                    }
                }
                .padding(10)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .background(Color(nsColor: .separatorColor))
        .frame(minWidth: 500, minHeight: 500)
    }
}

struct OutputView: NSViewRepresentable {
    let text: String
    let failed: Bool
    let waiting: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.isAutomaticQuoteSubstitutionEnabled = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
        view.backgroundColor = failed ? NSColor.systemRed.withAlphaComponent(0.12) : .textBackgroundColor
        view.textColor = waiting ? .secondaryLabelColor : .textColor
    }
}

/// Handle the editor's first Return and multiline Tab behavior.
struct EditorKeyHandler: NSViewRepresentable {
    func makeNSView(context: Context) -> EditorAccessoryView {
        let view = EditorAccessoryView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard let view, event.window === view.window,
                  event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                  let editor = event.window?.firstResponder as? NSTextView, editor.isEditable,
                  editor.responds(to: #selector(CodeEditorActions.shiftRight(_:))) else { return event }
            if (event.keyCode == 36 || event.keyCode == 76), editor.string.isEmpty, !editor.hasMarkedText() {
                // The editor's first Return otherwise inserts a newline with the wrong font.
                editor.insertText("\n", replacementRange: editor.selectedRange())
                return nil
            }
            guard event.keyCode == 48 else { return event }
            let text = editor.string as NSString
            let ranges = editor.selectedRanges.map(\.rangeValue)
            guard ranges.allSatisfy({ $0.location != NSNotFound && NSMaxRange($0) <= text.length }),
                  ranges.contains(where: { text.substring(with: $0).rangeOfCharacter(from: .newlines) != nil })
            else { return event }
            var insertions: [Int] = []
            for range in ranges {
                let last = range.length == 0 ? range.location : NSMaxRange(range) - 1
                var line = text.lineRange(for: NSRange(location: range.location, length: 0))
                while true {
                    insertions.append(line.location)
                    let next = NSMaxRange(line)
                    if next > last || next >= text.length || next <= line.location { break }
                    line = text.lineRange(for: NSRange(location: next, length: 0))
                }
            }
            _ = NSApp.sendAction(#selector(CodeEditorActions.shiftRight(_:)), to: editor, from: nil)
            // The editor adjusts selections as if each tab were two characters wide.
            guard (editor.string as NSString).length - text.length == insertions.count else { return nil }
            editor.selectedRanges = ranges.map { range in
                let start = range.location + insertions.filter { $0 <= range.location }.count
                let end = NSMaxRange(range) + insertions.filter { $0 < NSMaxRange(range) }.count
                return NSValue(range: NSRange(location: start, length: max(0, end - start)))
            }
            return nil
        }
        return view
    }
    func updateNSView(_ view: EditorAccessoryView, context: Context) {
        view.configureScrollView()
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var monitor: Any?
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// Configure the editor's scroll view after SwiftUI attaches the background view.
final class EditorAccessoryView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in self?.configureScrollView() }
    }

    func configureScrollView() {
        var ancestor = superview
        while let view = ancestor {
            if let scroll = findEditorScrollView(in: view) {
                guard !scroll.autohidesScrollers else { return }
                scroll.autohidesScrollers = true
                scroll.tile()
                scroll.reflectScrolledClipView(scroll.contentView)
                return
            }
            ancestor = view.superview
        }
    }

    private func findEditorScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView,
           let editor = scroll.documentView as? NSTextView,
           editor.isEditable,
           editor.responds(to: #selector(CodeEditorActions.shiftRight(_:))) {
            return scroll
        }
        for child in view.subviews {
            if let found = findEditorScrollView(in: child) { return found }
        }
        return nil
    }
}
