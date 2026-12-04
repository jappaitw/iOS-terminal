import SwiftUI
import SwiftTerm

struct TerminalPanel: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            header
            if let session = workspace.activeTerminal {
                TerminalBody(session: session, workspace: workspace).id(session.id)
            } else {
                VStack(spacing: 12) {
                    if workspace.canOpenTerminal {
                        Button { workspace.newTerminal() } label: { Label("New Terminal", systemImage: "plus") }
                        if !workspace.isRemote {
                            Text("Runs PocketCode's local shell on this device — not bash.\nType `help` for the commands.")
                                .multilineTextAlignment(.center).font(.caption).foregroundStyle(VS.textDim)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(VS.panelBG)
        // Terminals are dark by convention regardless of the app appearance.
        // Pinning the environment makes the adaptive VS colors (and any system
        // colors) in this subtree resolve to their dark variants in light mode.
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("TERMINAL").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.text)
                .padding(.horizontal, 12)
                .overlay(alignment: .bottom) { Rectangle().fill(VS.text).frame(height: 1).padding(.horizontal, 12).offset(y: 9) }
                .layoutPriority(1)
            Spacer(minLength: 4)
            // The ONLY compressible element: with several tabs open the row would
            // otherwise overflow and push the trailing buttons off-screen (the "…"
            // became untappable). The chips scroll, so squeezing this is harmless.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(workspace.terminals) { s in
                        TerminalTabChip(session: s, active: s.id == workspace.activeTerminalID) {
                            workspace.activeTerminalID = s.id
                        }
                    }
                }
            }
            .frame(maxWidth: 220)
            Group {
                Button { workspace.newTerminal() } label: { Image(systemName: "plus") }
                // AI agent tab. Tap = default backend from Settings; hold to pick the
                // model for THIS tab — several agents on different models run in parallel.
                Menu {
                    Button { workspace.newTerminal(agent: true, backend: "codex") } label: {
                        Label("Codex (GPT)", systemImage: "cloud")
                    }
                    Button { workspace.newTerminal(agent: true, backend: "claude") } label: {
                        Label("Claude", systemImage: "cloud")
                    }
                    if ModelStore.shared.activeModelID != nil {
                        Button { workspace.newTerminal(agent: true, backend: "pocode") } label: {
                            Label("Local model (offline)", systemImage: "iphone")
                        }
                    }
                } label: {
                    Image(systemName: "sparkles")
                } primaryAction: {
                    workspace.newTerminal(agent: true)
                }
                if let s = workspace.activeTerminal {
                    Button { workspace.killTerminal(s) } label: { Image(systemName: "trash") }
                    TerminalMenu(session: s)
                }
            }
            .font(.system(size: 14))
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
            .layoutPriority(1)
            .disabled(!workspace.canOpenTerminal)
            Spacer(minLength: 6).frame(maxWidth: 6)
        }
        .foregroundStyle(VS.text)
        .frame(height: 35)
        .overlay(alignment: .top) { Rectangle().fill(VS.border).frame(height: 1) }
    }
}

/// The terminal, its key row, and (once the shell has ended) a restart banner.
private struct TerminalBody: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var workspace: Workspace
    @ObservedObject private var settings = AppSettings.shared
    @State private var restarting = false

    var body: some View {
        TerminalHost(session: session)
        if let link = session.detectedLink {
            LinkBar(link: link, onOpen: { session.openLink(link) }) { session.detectedLink = nil }
        }
        if !session.isRunning {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle").foregroundStyle(VS.textDim)
                Text(session.exitMessage ?? "Process exited")
                    .font(.system(size: 12)).foregroundStyle(VS.text).lineLimit(2)
                Spacer()
                Button {
                    restarting = true
                    Task {
                        await workspace.restart(session)
                        restarting = false
                        _ = session.terminalView.becomeFirstResponder()
                    }
                } label: {
                    HStack(spacing: 4) {
                        if restarting { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                        Text("Restart")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color(hex: 0x0E639C), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                }
                .disabled(restarting)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(hex: 0x252526))
            .overlay(alignment: .top) { Rectangle().fill(VS.border).frame(height: 1) }
        } else if settings.showKeyRow {
            TerminalKeyRow(session: session)
        }
    }
}

private struct TerminalTabChip: View {
    @ObservedObject var session: TerminalSession
    let active: Bool
    let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                Image(systemName: "terminal").font(.system(size: 10))
                Text(session.title).lineLimit(1)
                if !session.isRunning { Circle().fill(VS.error).frame(width: 5, height: 5) }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(active ? VS.selection : Color.clear, in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(active ? Color.white : VS.textDim)
        }
        .buttonStyle(.plain)
    }
}

/// Terminal actions. Copy / Paste / Select are also on SwiftTerm's own long-press menu;
/// these live in a button so they never fight the selection gesture.
private struct TerminalMenu: View {
    let session: TerminalSession
    @ObservedObject private var settings = AppSettings.shared
    @State private var showLinks = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        Menu {
            Button { session.terminalView.paste(nil) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(!UIPasteboard.general.hasStrings)
            Button { session.terminalView.selectAll(nil) } label: { Label("Select All", systemImage: "selection.pin.in.out") }
            Button { session.clearScreen() } label: { Label("Clear", systemImage: "clear") }
            Button { showLinks = true } label: { Label("Open Link…", systemImage: "link") }
            Button { newName = session.title; renaming = true } label: { Label("Rename Tab…", systemImage: "pencil") }
            Divider()
            ControlGroup {
                Button { settings.clampTerminalFont(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                Button { settings.clampTerminalFont(1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
            } label: { Text("Font Size \(Int(settings.terminalFontSize))") }
        } label: { Image(systemName: "ellipsis") }
        .accessibilityLabel("Terminal Actions")
        .sheet(isPresented: $showLinks) {
            LinksSheet(links: session.visibleLinks().reversed()) { link in session.openLink(link) }
        }
        .alert("Rename Tab", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let trimmed = newName.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { session.title = trimmed }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Bar shown when a URL appears in the output: the remote program can't open the
/// phone's browser, so offer it here (e.g. `claude` / `gh auth login` sign-in links).
private struct LinkBar: View {
    let link: String
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(VS.accent)
            Text(TerminalLinks.display(link))
                .font(.system(size: 12, design: .monospaced)).foregroundStyle(VS.text)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Button(copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = link
                copied = true
            }
            .font(.system(size: 13))
            Button(action: onOpen) {
                Text("Open").font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color(hex: 0x0E639C), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
            }
            Button(action: onDismiss) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)) }
                .foregroundStyle(VS.textDim)
                .accessibilityLabel("Dismiss link")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color(hex: 0x252526))
        .overlay(alignment: .top) { Rectangle().fill(VS.border).frame(height: 1) }
        .onChange(of: link) { _, _ in copied = false }
    }
}

/// All URLs currently on screen, newest first.
private struct LinksSheet: View {
    let links: [String]
    let onOpen: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if links.isEmpty {
                    Text("No links on the screen.").foregroundStyle(.secondary)
                }
                ForEach(links, id: \.self) { link in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(link).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).lineLimit(4)
                        HStack {
                            Button {
                                dismiss()
                                // Present after this sheet is gone.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onOpen(link) }
                            } label: { Label("Open", systemImage: "safari") }
                                .buttonStyle(.borderedProminent)
                            Button { UIPasteboard.general.string = link; dismiss() } label: { Label("Copy", systemImage: "doc.on.doc") }
                                .buttonStyle(.bordered)
                        }
                        .font(.callout)
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Links")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

enum TerminalLinks {
    /// "claude.com/cai/oauth/authorize?…" — host and path, for the compact bar.
    static func display(_ link: String) -> String {
        guard let url = URL(string: link), let host = url.host else { return link }
        return host + url.path + (url.query == nil ? "" : "?…")
    }
}

/// Terminal keys the iOS keyboard lacks, on the shared key row.
private struct TerminalKeyRow: View {
    let session: TerminalSession
    @State private var ctrlOn = false

    var body: some View {
        KeyRow(keys: [
            .icon("arrow.right.to.line", id: "tab") { send("\t") },
            .text("esc") { send("\u{1b}") },
            RowKey(id: "ctrl", title: "ctrl", highlighted: ctrlOn) {
                session.terminalView.controlModifier.toggle()
                ctrlOn = session.terminalView.controlModifier
            },
        ] + ["~", "|", "/", "-", "_", "$", "\"", "'"].map { s in RowKey.text(s) { send(s) } } + [
            arrow("arrow.left", "D"), arrow("arrow.down", "B"), arrow("arrow.up", "A"), arrow("arrow.right", "C"),
        ], trailing: .icon("keyboard.chevron.compact.down", id: "hide keyboard") { _ = session.terminalView.resignFirstResponder() })
        // SwiftTerm resets its ctrl latch after the next key; mirror that.
        .onReceive(NotificationCenter.default.publisher(for: .terminalViewControlModifierReset)) { _ in ctrlOn = false }
    }

    private func send(_ s: String) { session.send(text: s); ctrlOn = session.terminalView.controlModifier }

    private func arrow(_ image: String, _ letter: String) -> RowKey {
        .icon(image, repeats: true) {
            let app = session.terminalView.getTerminal().applicationCursor
            send("\u{1b}" + (app ? "O" : "[") + letter)
        }
    }
}

/// Embeds the session's long-lived SwiftTerm view.
private struct TerminalHost: UIViewRepresentable {
    let session: TerminalSession
    @Environment(\.panelActive) private var active

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = UIColor(hex: 0x1E1E1E)
        // Pinch to change the font size (does not interfere with long-press selection).
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinched(_:)))
        container.addGestureRecognizer(pinch)
        attach(session.terminalView, to: container)
        DispatchQueue.main.async { _ = session.terminalView.becomeFirstResponder() }
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        if session.terminalView.superview !== container { attach(session.terminalView, to: container) }
        container.isUserInteractionEnabled = active
        if context.coordinator.wasActive && !active { _ = session.terminalView.resignFirstResponder() }
        context.coordinator.wasActive = active
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator: NSObject {
        var wasActive = true
        private var startSize: Double = 12
        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            let settings = AppSettings.shared
            switch g.state {
            case .began: startSize = settings.terminalFontSize
            case .changed:
                let target = (startSize * Double(g.scale)).rounded()
                if target != settings.terminalFontSize {
                    settings.terminalFontSize = min(max(target, AppSettings.fontRange.lowerBound), AppSettings.fontRange.upperBound)
                }
            default: break
            }
        }
    }

    private func attach(_ tv: UIView, to container: UIView) {
        tv.removeFromSuperview()
        tv.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tv)
        NSLayoutConstraint.activate([
            tv.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            tv.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            tv.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            tv.bottomAnchor.constraint(equalTo: container.keyboardLayoutGuide.topAnchor),
        ])
    }
}
