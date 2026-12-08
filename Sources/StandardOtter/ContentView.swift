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
                .background(MultilineTabHandler())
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
                HStack {
                    Text("When a new run starts:").font(.callout)
                    Picker("When a new run starts", selection: Binding(get: { model.state.stopPrevious }, set: { model.state.stopPrevious = $0; model.changed?() })) {
                        Text("Let previous runs finish").tag(false)
                        Text("Stop previous runs").tag(true)
                    }
                    .labelsHidden().fixedSize()
                    Spacer()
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

/// Send Tab on a multiline selection to the editor's existing indent action.
struct MultilineTabHandler: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            guard let view, event.window === view.window, event.keyCode == 48,
                  event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                  let editor = event.window?.firstResponder as? NSTextView, editor.isEditable,
                  let range = editor.selectedRanges.first?.rangeValue, range.length > 0,
                  NSMaxRange(range) <= (editor.string as NSString).length,
                  (editor.string as NSString).substring(with: range).contains("\n"),
                  editor.responds(to: #selector(CodeEditorActions.shiftRight(_:))) else { return event }
            let originalLength = (editor.string as NSString).length
            _ = NSApp.sendAction(#selector(CodeEditorActions.shiftRight(_:)), to: editor, from: nil)
            // The editor inserts literal tabs, but its indent action adjusts the selection
            // as if each tab were two characters wide. Correct the resulting range.
            let inserted = (editor.string as NSString).length - originalLength
            if inserted > 0 {
                editor.setSelectedRange(NSRange(location: range.location + 1, length: range.length + inserted - 1))
            }
            return nil
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var monitor: Any?
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
