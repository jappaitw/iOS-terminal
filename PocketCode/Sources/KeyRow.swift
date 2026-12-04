import SwiftUI

/// Whether the panel a view lives in is the one on screen. On iPhone the panels are stacked
/// in a ZStack; `allowsHitTesting(false)` does not stop the gesture recognizers inside
/// UIKit-backed views (terminal, code editor), so those switch off interaction themselves.
private struct PanelActiveKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var panelActive: Bool {
        get { self[PanelActiveKey.self] }
        set { self[PanelActiveKey.self] = newValue }
    }
}

/// One key on the extra key row.
struct RowKey: Identifiable {
    let id: String
    var title: String?
    var image: String?
    var highlighted = false
    /// Hold-to-repeat (arrows, delete, indent) — a short delay then continuous fire.
    var repeats = false
    var action: () -> Void

    static func text(_ t: String, _ action: @escaping () -> Void) -> RowKey { RowKey(id: t, title: t, action: action) }
    static func icon(_ name: String, id: String? = nil, repeats: Bool = false, _ action: @escaping () -> Void) -> RowKey {
        RowKey(id: id ?? name, image: name, repeats: repeats, action: action)
    }
}

/// A key-row pill. `repeats` keys fire once on press, then auto-repeat while held
/// (0.35s initial delay, then ~18/s) like a hardware key.
private struct PillButton: View {
    let key: RowKey
    @State private var delay: Timer?
    @State private var repeatTimer: Timer?

    var body: some View {
        label
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if delay == nil && repeatTimer == nil { begin() } }
                .onEnded { _ in end() })
            .accessibilityLabel(key.title ?? key.id)
    }

    private var label: some View {
        Group {
            if let t = key.title { Text(t).font(.system(size: 14, weight: .medium, design: .monospaced)) }
            else if let i = key.image { Image(systemName: i).font(.system(size: 14)) }
        }
        .foregroundStyle(Color(hex: 0xE0E0E0))
        .frame(minWidth: 18)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .background(key.highlighted ? Color(hex: 0x0E639C) : Color(hex: 0x3C3C3C), in: RoundedRectangle(cornerRadius: 6))
    }

    private func begin() {
        key.action()
        guard key.repeats else { return }
        delay = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
            repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.055, repeats: true) { _ in key.action() }
        }
    }
    private func end() {
        delay?.invalidate(); delay = nil
        repeatTimer?.invalidate(); repeatTimer = nil
    }
}

/// The extra key row shared by the editor and terminal. It is part of the layout
/// (sits above the status bar and tabs), not a keyboard accessory, so it never floats
/// over content or the home indicator and looks the same everywhere.
struct KeyRow: View {
    let keys: [RowKey]
    /// Pinned at the far right, outside the scroll area — the dismiss-keyboard
    /// key lives here so it is always reachable without scrolling.
    var trailing: RowKey?
    static let height: CGFloat = 42

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(keys) { key in pill(key) }
                }
                .padding(.horizontal, 8)
            }
            if let trailing {
                pill(trailing)
                    .padding(.trailing, 8)
                    .background(Color(hex: 0x252526))
                    .overlay(alignment: .leading) { Rectangle().fill(Color(hex: 0x444444)).frame(width: 1) }
            }
        }
        .frame(height: Self.height)
        .background(Color(hex: 0x252526))
        .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0x444444)).frame(height: 1) }
    }

    private func pill(_ key: RowKey) -> some View { PillButton(key: key) }
}
