import EarlCore
import SwiftUI

// Settings controls, one vocabulary: a switch turns a whole capability on or
// off (on its tile); a segmented control picks one of two to four; a menu
// picks one of many; model tiles pick a model; checkboxes pick several from a
// list. Every label sits right beside its control, never across the panel.

// MARK: - A question and its answers

/// A short question with its controls right under it.
struct OptionGroup<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Paper.ink)
            content
            if let note {
                Text(note)
                    .font(.system(size: 14))
                    .foregroundStyle(Paper.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - A label and its control, side by side

/// A setting as a form row: the label (and a short note) in a fixed column,
/// the control right beside it.
struct OptionRow<Control: View>: View {
    let label: String
    var note: String?
    @ViewBuilder var control: Control

    static var labelWidth: CGFloat { 168 }

    var body: some View {
        // Side by side when it fits; the label over its control when it doesn't.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                // Level with the first line of the control, also when the control is a list.
                labels.frame(width: Self.labelWidth, alignment: .leading).padding(.top, 5)
                HStack(spacing: 10) { control }.fixedSize()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                labels
                HStack(spacing: 10) { control }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Paper.ink)
            if let note {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(Paper.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One of two to four, as a large native segmented control.
struct Segmented<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        Picker(label, selection: $selection.animation(SettingsMotion.quick)) {
            ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .fixedSize()
    }
}

/// One of many, as a large menu.
struct MenuPick<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        Picker(label, selection: $selection.animation(SettingsMotion.quick)) {
            ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.large)
        .fixedSize()
    }
}

/// An on/off option inside a panel: a switch right beside its words.
struct SwitchRow: View {
    let label: String
    var note: String?
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        OptionRow(label: label, note: note) {
            Toggle(label, isOn: $isOn.animation(SettingsMotion.quick))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.large)
                .disabled(disabled)
        }
    }
}

// MARK: - Big checkbox

/// A checkbox you can't miss: a 24 pt box with the words right beside it, and
/// the whole row clickable. Settings use it for every on/off option.
struct BigCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        BigCheck(configuration: configuration)
    }
}

private struct BigCheck: View {
    let configuration: ToggleStyleConfiguration
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let on = configuration.isOn
        Button {
            withAnimation(.snappy(duration: 0.18)) { configuration.isOn.toggle() }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(on ? Paper.accent : Paper.card)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(on ? Paper.accent : Paper.inkMuted.opacity(0.6), lineWidth: 1.5)
                    if on {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Paper.onColor)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .frame(width: 24, height: 24)
                configuration.label
                    .font(.system(size: 16))
                    .foregroundStyle(Paper.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(hovering && enabled ? Paper.paperSoft : .clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -10)
        .opacity(enabled ? 1 : 0.5)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(on ? "On" : "Off")
    }
}

extension ToggleStyle where Self == BigCheckStyle {
    static var bigCheck: BigCheckStyle { .init() }
}

// MARK: - A choice with a size: models

/// A model, always the same tile: its name (a check when it's the one in
/// use), one line on what it's good at, and at the bottom its size, a
/// download pill, or the download's progress. Click a downloaded tile to use it.
struct ModelTile: View {
    let name: String
    let note: String
    let size: String
    let installed: Bool
    let selected: Bool
    var progress: Double?
    var recommended = false
    /// Nil when there's nothing to choose between (a single model).
    var choose: (() -> Void)?
    let download: () -> Void
    var cancel: (() -> Void)?
    var delete: (() -> Void)?
    @State private var hovering = false

    static let height: CGFloat = 118

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if recommended {
                    Image(systemName: "star.fill").font(.system(size: 11)).foregroundStyle(Paper.ok)
                        .help("Recommended")
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 17)).foregroundStyle(Paper.ink)
                }
            }
            Text(note)
                .font(.system(size: 13))
                .foregroundStyle(Paper.inkMuted)
                .lineLimit(2, reservesSpace: true)
            Spacer(minLength: 6)
            HStack(spacing: 8) {
                if let progress {
                    ProgressView(value: progress).tint(Paper.ink).frame(maxWidth: 120)
                    Text("\(Int(progress * 100))%").font(.system(size: 13).monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    if let cancel {
                        Button(action: cancel) { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(Paper.inkMuted).help("Cancel download")
                    }
                } else if installed {
                    Text(size).font(.system(size: 13).monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    if let delete, !selected, hovering {
                        Button(action: delete) { Image(systemName: "trash") }
                            .buttonStyle(.plain).foregroundStyle(Paper.inkMuted).help("Move \(name) to the Trash")
                    }
                } else {
                    DownloadButton(name: name, size: size, action: download)
                }
            }
            .frame(height: 26)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .topLeading)
        .background(selected ? Paper.paperSoft : Paper.card, in: shape)
        .overlay(shape.strokeBorder(selected ? Paper.ink : hovering && installed && choose != nil ? Paper.inkMuted.opacity(0.5) : Paper.hairline,
                                    lineWidth: selected ? 1.5 : 1))
        .contentShape(shape)
        .onTapGesture { if installed, let choose { withAnimation(SettingsMotion.quick) { choose() } } }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A model behind a download slot, as a model tile.
struct SlotModelTile: View {
    let slot: ModelSlot
    let name: String
    let note: String
    let size: String
    var download: (() -> Void)?

    var body: some View {
        ModelTile(name: name, note: note, size: slot.installedBytes.map(Format.bytes) ?? size,
                  installed: slot.installedBytes != nil, selected: false, progress: slot.progress,
                  download: { (download ?? slot.download)() }, cancel: { slot.cancel() }, delete: { slot.delete() })
            .onAppear { slot.refresh() }
    }
}

/// Model tiles side by side, as many as fit.
struct ModelTiles<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
            content
        }
    }
}

// MARK: - Layouts

/// Lays children out left to right and wraps, like words.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        let used = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        var y: CGFloat = 0
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.items.isEmpty {
                rows.append(row)
                y += row.height + lineSpacing
                row = Row(y: y)
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.items.append(i)
            row.height = max(row.height, size.height)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Buttons that look and act like buttons

/// Download: says so, says how much room it takes, lights up under the
/// pointer, shows the hand, and explains itself in a tooltip.
struct DownloadButton: View {
    let name: String
    let size: String
    var short = false
    var urgent = false
    let action: () -> Void

    var body: some View {
        PillButton(title: short ? size : "Download \(size)", symbol: "arrow.down.circle.fill", urgent: urgent,
                   help: "Download \(name) to this Mac (\(size))", action: action)
    }
}

/// A small capsule button: a filled symbol, a few words, a hover highlight
/// and the pointing hand.
struct PillButton: View {
    let title: String
    let symbol: String
    var urgent = false
    var help: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(urgent ? Paper.onColor : Paper.ink)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(fill, in: Capsule())
                .overlay { if !urgent { Capsule().strokeBorder(hovering ? Paper.ink.opacity(0.5) : Paper.hairline) } }
                .contentShape(Capsule())
                .scaleEffect(hovering && enabled ? 1.03 : 1)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { inside in withAnimation(SettingsMotion.quick) { hovering = inside } }
        .pointerStyle(.link)
        .help(help ?? title)
        .accessibilityLabel(help ?? title)
    }

    private var fill: Color {
        if urgent { return hovering ? Paper.error.opacity(0.85) : Paper.error }
        return hovering ? Paper.card : Paper.paperSoft
    }
}
