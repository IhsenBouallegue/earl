import SwiftUI

// Settings, built like Control Center: fixed tiles on a four-column grid,
// small, wide and large. The round glyph turns a capability on or off; the
// rest of the tile opens its panel under the tile's row, with a preview of
// what Earl will do beside the controls. Tiles never change size or order;
// rows below the panel move down to make room. Beside the board, Earl's plan
// shows every step at a glance.

// MARK: - The capabilities

enum SettingsPhase: Int, CaseIterable, Identifiable {
    case before, during, after, mac

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .before: "Before the call"
        case .during: "During the call"
        case .after: "After the call"
        case .mac: "On this Mac"
        }
    }
}

/// Every capability, in board order.
enum SettingsCapability: String, CaseIterable, Identifiable {
    case calls, calendar, briefs
    case recording, whosTalking, captions, shortcut
    case transcript, notes, speakers, vocabulary
    case privacy, storage, general

    var id: String { rawValue }

    var phase: SettingsPhase {
        switch self {
        case .calls, .calendar, .briefs: .before
        case .recording, .whosTalking, .captions, .shortcut: .during
        case .transcript, .notes, .speakers, .vocabulary: .after
        case .privacy, .storage, .general: .mac
        }
    }

    static func inPhase(_ phase: SettingsPhase) -> [SettingsCapability] { allCases.filter { $0.phase == phase } }

    /// The tile's size: each phase fills whole rows of four.
    var size: TileSize {
        switch self {
        case .transcript, .notes: .large
        case .calls, .speakers, .vocabulary, .storage: .wide
        default: .small
        }
    }

    var title: String {
        switch self {
        case .calls: "Noticing calls"
        case .calendar: "Calendar"
        case .briefs: "Briefs"
        case .shortcut: "Shortcut"
        case .recording: "Recording"
        case .whosTalking: "Who's talking"
        case .captions: "Live captions"
        case .transcript: "Transcript"
        case .vocabulary: "Vocabulary"
        case .speakers: "Speakers"
        case .notes: "Notes"
        case .privacy: "Privacy"
        case .storage: "Storage"
        case .general: "General"
        }
    }

    /// What it does, in a few words. Shown when its panel is open.
    var blurb: String {
        switch self {
        case .calls: "Spots calls in your apps."
        case .calendar: "Names meetings, knows who's invited."
        case .briefs: "What's still open, before repeat meetings."
        case .shortcut: "Record from any app."
        case .recording: "Your mic and the call, kept apart."
        case .whosTalking: "A face for each voice, live."
        case .captions: "The words, as they're said."
        case .transcript: "Every word, after the call."
        case .vocabulary: "Words spelled your way."
        case .speakers: "Who said what."
        case .notes: "Decisions, to-dos, open questions."
        case .privacy: "What stays after transcribing."
        case .storage: "Where everything lives."
        case .general: "Login, updates, diagnostics."
        }
    }

    var symbol: String {
        switch self {
        case .calls: "phone.arrow.up.right.fill"
        case .calendar: "calendar"
        case .briefs: "list.clipboard.fill"
        case .shortcut: "command"
        case .recording: "mic.fill"
        case .whosTalking: "person.2.wave.2.fill"
        case .captions: "captions.bubble.fill"
        case .transcript: "doc.plaintext.fill"
        case .vocabulary: "character.book.closed.fill"
        case .speakers: "person.3.sequence.fill"
        case .notes: "note.text"
        case .privacy: "lock.shield.fill"
        case .storage: "internaldrive.fill"
        case .general: "gearshape.fill"
        }
    }
}

enum TileSize: Equatable {
    case small, wide, large

    var columns: Int { self == .small ? 1 : 2 }
    var rows: Int { self == .large ? 2 : 1 }
}

/// What a tile shows: a status for its glyph, its value, and its switch when
/// it has one (the glyph is that switch).
struct CapabilityState {
    enum Status: Equatable {
        case on, off
        /// Needs you (a permission, a missing model).
        case needs(String)
        /// A download in progress.
        case working(Double?)

        var needsYou: Bool { if case .needs = self { true } else { false } }
        var isWorking: Bool { if case .working = self { true } else { false } }
    }

    var status: Status
    /// The current value, in sentence case: "Asks you", "Large v3 Turbo".
    var value: String
    var toggle: Binding<Bool>?
    /// False while the capability can't work (a missing model, no access): the switch greys out.
    var toggleEnabled = true
    /// What to do next, right on the tile: download the model, allow access.
    var next: TileAction?
}

/// The one thing to do now, as a pill in the tile's top right corner.
struct TileAction {
    let title: String
    let symbol: String
    var help: String?
    let perform: () -> Void
}

/// One step of Earl's plan, tied to the capability it describes.
struct PlanLine: Identifiable {
    let capability: SettingsCapability
    let text: String
    var on = true
    var needsYou = false
    var symbol: String?
    var id: String { capability.rawValue + "|" + text }
}

enum SettingsMotion {
    /// Opening and closing a panel: firm, a touch of give.
    static let open = Animation.spring(duration: 0.36, bounce: 0.1)
    static let quick = Animation.easeOut(duration: 0.16)
}

// MARK: - The glyph

/// A tile's round glyph: filled ink when on, soft when off, red when it
/// needs you. It shows the state; the tile's switch changes it.
struct TileGlyph: View {
    let capability: SettingsCapability
    let status: CapabilityState.Status
    var size: CGFloat = 40

    var body: some View {
        mark.accessibilityHidden(true)
    }

    /// Bounces when this changes: the tile opened, closed or switched.
    var bounce = 0

    private var mark: some View {
        let color: Color = switch status {
        case .on, .working: Paper.ink
        case .needs: Paper.error
        case .off: Paper.inkMuted
        }
        return Image(systemName: capability.symbol)
            .font(.system(size: size * 0.78, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(color)
            .symbolEffect(.bounce, value: bounce)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size, alignment: .leading)
            .animation(SettingsMotion.quick, value: status)
    }
}

// MARK: - A list inside a tile

/// A tile's quick settings as a small inset list that fills its room: one
/// row per choice or option, the control at the row's end.
struct TileList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(maxWidth: .infinity)
    }
}

struct TileListRow<Trailing: View>: View {
    let title: String
    var selected = false
    var last = false
    var action: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 13.5, weight: selected ? .medium : .regular))
                .foregroundStyle(Paper.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(Paper.hairline).frame(height: 1).padding(.leading, 10) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let action { withAnimation(SettingsMotion.quick) { action() } } }
        .pointerStyle(action == nil ? .default : .link)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

extension TileListRow where Trailing == AnyView {
    /// A choice: a check on the chosen row.
    static func choice(_ title: String, selected: Bool, last: Bool = false, _ action: @escaping () -> Void) -> TileListRow {
        TileListRow(title: title, selected: selected, last: last, action: action) {
            AnyView(Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                .foregroundStyle(Paper.ink).opacity(selected ? 1 : 0))
        }
    }

    /// One of several on/off options: a check when on, the whole row toggles.
    static func check(_ title: String, isOn: Binding<Bool>, last: Bool = false) -> TileListRow {
        TileListRow(title: title, selected: isOn.wrappedValue, last: last, action: { isOn.wrappedValue.toggle() }) {
            AnyView(Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                .foregroundStyle(Paper.ink).opacity(isOn.wrappedValue ? 1 : 0))
        }
    }
}

// MARK: - A tile

/// One capability on the board. Its switch, when it has one, sits top right;
/// clicking anywhere else opens or closes its panel.
struct CapabilityTile<Extra: View>: View {
    let capability: SettingsCapability
    let state: CapabilityState
    let open: Bool
    /// Earl's plan is pointing at this tile.
    var highlighted = false
    let action: () -> Void
    /// Large tiles: what it runs on, under the value.
    var footnote: String?
    /// Wide and large tiles: a quick control or a glance in their extra room.
    @ViewBuilder var extra: Extra

    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var bounce = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        // The tile is exactly its grid slot: content can't stretch it, so
        // tiles side by side always match.
        Color.clear
            .overlay(alignment: .topLeading) {
                content.padding(16)
            }
            .clipShape(shape)
            // Open, the tile is drawn as one piece with its panel (TileGrid's outline).
            .background { if !open { shape.fill(Paper.card) } }
            .overlay {
                if !open {
                    shape.strokeBorder(highlighted || hovering ? Paper.ink.opacity(0.35) : Paper.hairline)
                }
            }
            .overlay(alignment: .topTrailing) { corner.padding(14) }
            // Keyboard focus only (clicks don't focus a tile): a quiet ink ring.
            .overlay { if focused && !open { shape.strokeBorder(Paper.ink, lineWidth: 2).padding(-4) } }
            .contentShape(shape)
            .onTapGesture(perform: action)
            .onHover { inside in withAnimation(SettingsMotion.quick) { hovering = inside } }
            .pointerStyle(.link)
            .onChange(of: open) { bounce += 1 }
            .onChange(of: state.status) { bounce += 1 }
            .focusable(interactions: .activate)
            .focusEffectDisabled()
            .focused($focused)
        .onKeyPress(.space) { action(); return .handled }
        .onKeyPress(.return) { action(); return .handled }
        .animation(SettingsMotion.quick, value: highlighted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(capability.title)
        .accessibilityValue(state.value)
        .accessibilityAction(named: open ? "Close" : "Open", action)
    }

    /// Top right: the next thing to do, then the switch (greyed while it can't work).
    /// A small tile has room for one: the next action wins.
    @ViewBuilder
    private var corner: some View {
        HStack(spacing: 8) {
            if let next = state.next, capability.size != .small {
                PillButton(title: next.title, symbol: next.symbol, urgent: state.status.needsYou,
                           help: next.help, action: next.perform)
            }
            if let toggle = state.toggle {
                Toggle(capability.title, isOn: toggle.animation(SettingsMotion.quick))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(!state.toggleEnabled)
                    .help(state.toggleEnabled ? (toggle.wrappedValue ? "Turn off" : "Turn on") : "Not ready yet")
            }
        }
    }

    /// The width of a wide tile's quick settings: enough for its words, no more.
    static var wideSlot: CGFloat { 136 }

    /// Wide tiles keep their corner clear when it holds something.
    private var cornerUsed: Bool { state.toggle != nil || state.next != nil }

    @ViewBuilder
    private var content: some View {
        switch capability.size {
        case .small:
            face
        case .wide:
            HStack(alignment: .bottom, spacing: 12) {
                face.frame(maxWidth: .infinity)
                extra
                    .frame(width: Self.wideSlot)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.top, cornerUsed ? 30 : 0) // clear of the corner
            }
        case .large:
            VStack(alignment: .leading, spacing: 14) {
                face.frame(height: 108)
                extra.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
    }

    /// Glyph on top, name and value at the bottom.
    private var face: some View {
        VStack(alignment: .leading, spacing: 2) {
            TileGlyph(capability: capability, status: state.status, bounce: bounce)
            Spacer(minLength: 2)
            Text(capability.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Paper.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            valueText
            if let footnote {
                Label(footnote, systemImage: "cpu")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Paper.inkMuted)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var valueText: some View {
        if let next = state.next, capability.size == .small {
            PillButton(title: next.title, symbol: next.symbol, urgent: state.status.needsYou,
                       help: next.help, action: next.perform)
                .padding(.top, 2)
        } else {
            valueLine
        }
    }

    @ViewBuilder
    private var valueLine: some View {
        switch state.status {
        case .needs(let text):
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Paper.error)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        default:
            Text(state.value)
                .font(.system(size: 14))
                .foregroundStyle(Paper.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
        }
    }
}

// MARK: - The open panel

/// An open capability, under its tile's row: its name, a preview of what Earl
/// will do, and the controls beside it.
struct CapabilityPanel<Preview: View, Controls: View>: View {
    let capability: SettingsCapability
    let close: () -> Void
    var hasPreview = true
    @ViewBuilder var preview: Preview
    @ViewBuilder var controls: Controls

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OpenOutline.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 24) {
            // The header: name and purpose on the left, the preview of what
            // Earl will do on the right, where the header has room.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    heading
                    Spacer(minLength: 0)
                    if hasPreview { previewCard }
                    closeButton
                }
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) { heading; Spacer(minLength: 12); closeButton }
                    if hasPreview { previewCard }
                }
            }
            controlsColumn
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(shape)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(capability.title)
                .font(.paperHeadline(size: 26))
                .foregroundStyle(Paper.ink)
                .fixedSize()
            Text(capability.blurb)
                .font(.system(size: 15))
                .foregroundStyle(Paper.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 150, idealWidth: 150, maxWidth: .infinity, alignment: .leading)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Paper.ink)
                .frame(width: 28, height: 28)
                .background(Paper.paperSoft, in: Circle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .keyboardShortcut(.cancelAction)
        .help("Close")
        .accessibilityLabel("Close \(capability.title)")
    }

    /// What Earl will do with these settings, small, in Earl's own UI.
    private var previewCard: some View {
        preview
            .allowsHitTesting(false)
            .padding(14)
            .frame(width: 240, alignment: .leading)
            .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Preview")
    }

    private var controlsColumn: some View {
        controls
            .environment(\.settingsDetail, true)
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Where the open tile and its panel are, for drawing them as one piece.
struct OpenOutlineKey: PreferenceKey {
    struct Value { var tile: Anchor<CGRect>?; var panel: Anchor<CGRect>? }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.tile = next.tile ?? value.tile
        value.panel = next.panel ?? value.panel
    }
}

/// The open tile and its panel as one shape: the tile runs down into the
/// panel like a tab, with rounded joins, so the panel is plainly the tile's.
struct OpenOutline: Shape {
    var tile: CGRect
    var panel: CGRect

    static let tileRadius: CGFloat = 18
    static let panelRadius: CGFloat = 20
    static let join: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let r = Self.tileRadius, pr = Self.panelRadius, f = Self.join
        let atLeft = tile.minX <= panel.minX + 0.5
        let atRight = tile.maxX >= panel.maxX - 0.5
        var p = Path()
        p.move(to: CGPoint(x: tile.minX + r, y: tile.minY))
        p.addLine(to: CGPoint(x: tile.maxX - r, y: tile.minY))
        p.addArc(tangent1End: CGPoint(x: tile.maxX, y: tile.minY), tangent2End: CGPoint(x: tile.maxX, y: tile.minY + r), radius: r)
        if atRight {
            p.addLine(to: CGPoint(x: tile.maxX, y: panel.maxY - pr))
        } else {
            p.addLine(to: CGPoint(x: tile.maxX, y: panel.minY - f))
            p.addArc(tangent1End: CGPoint(x: tile.maxX, y: panel.minY), tangent2End: CGPoint(x: tile.maxX + f, y: panel.minY), radius: f)
            p.addLine(to: CGPoint(x: panel.maxX - pr, y: panel.minY))
            p.addArc(tangent1End: CGPoint(x: panel.maxX, y: panel.minY), tangent2End: CGPoint(x: panel.maxX, y: panel.minY + pr), radius: pr)
            p.addLine(to: CGPoint(x: panel.maxX, y: panel.maxY - pr))
        }
        p.addArc(tangent1End: CGPoint(x: panel.maxX, y: panel.maxY), tangent2End: CGPoint(x: panel.maxX - pr, y: panel.maxY), radius: pr)
        p.addLine(to: CGPoint(x: panel.minX + pr, y: panel.maxY))
        p.addArc(tangent1End: CGPoint(x: panel.minX, y: panel.maxY), tangent2End: CGPoint(x: panel.minX, y: panel.maxY - pr), radius: pr)
        if atLeft {
            p.addLine(to: CGPoint(x: tile.minX, y: tile.minY + r))
        } else {
            p.addLine(to: CGPoint(x: panel.minX, y: panel.minY + pr))
            p.addArc(tangent1End: CGPoint(x: panel.minX, y: panel.minY), tangent2End: CGPoint(x: panel.minX + pr, y: panel.minY), radius: pr)
            p.addLine(to: CGPoint(x: tile.minX - f, y: panel.minY))
            p.addArc(tangent1End: CGPoint(x: tile.minX, y: panel.minY), tangent2End: CGPoint(x: tile.minX, y: panel.minY - f), radius: f)
            p.addLine(to: CGPoint(x: tile.minX, y: tile.minY + r))
        }
        p.addArc(tangent1End: CGPoint(x: tile.minX, y: tile.minY), tangent2End: CGPoint(x: tile.minX + r, y: tile.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

extension View {
    /// Draws the open tile and its panel, reported by `OpenOutlineKey`, as one piece behind them.
    func openOutline() -> some View {
        backgroundPreferenceValue(OpenOutlineKey.self) { value in
            GeometryReader { geo in
                if let t = value.tile, let p = value.panel {
                    let shape = OpenOutline(tile: geo[t], panel: geo[p])
                    shape.fill(Paper.card)
                        .shadow(color: .black.opacity(0.10), radius: 18, x: 0, y: 8)
                        .overlay(shape.stroke(Paper.ink.opacity(0.9), lineWidth: 1.5))
                        .transition(.opacity)
                }
            }
        }
    }
}

// MARK: - The grid

/// What a child of `TileGrid` is.
enum TileRole: Equatable { case tile(TileSize, open: Bool), panel }

struct TileRoleKey: LayoutValueKey {
    static let defaultValue: TileRole = .tile(.small, open: false)
}

/// Tiles on a fixed grid (four columns, two when narrow), each packed in
/// order into the first free cells. An open tile's panel goes under the rows
/// its tile shares, full width; the rows after it move down. Tiles never resize.
struct TileGrid: Layout {
    var spacing: CGFloat = 12
    var rowHeight: CGFloat = 128
    var minColumn: CGFloat = 116

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 4 * minColumn + 3 * spacing
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = arrange(width: bounds.width, subviews: subviews)
        for (i, sub) in subviews.enumerated() {
            guard let frame = plan.frames[i] else {
                sub.place(at: CGPoint(x: bounds.minX, y: bounds.minY), proposal: .zero)
                continue
            }
            sub.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                      proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private struct Plan { var frames: [Int: CGRect] = [:]; var height: CGFloat = 0 }
    private struct Cell { var row: Int; var col: Int; var w: Int; var h: Int }

    private func arrange(width: CGFloat, subviews: Subviews) -> Plan {
        let columns = width >= 4 * minColumn + 3 * spacing ? 4 : 2
        let column = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var taken: [[Bool]] = []
        var cells: [Int: Cell] = [:]
        var openIndex: Int?
        var panelIndex: Int?

        func fits(_ r: Int, _ c: Int, _ w: Int, _ h: Int) -> Bool {
            guard c + w <= columns else { return false }
            for rr in r..<(r + h) where rr < taken.count {
                for cc in c..<(c + w) where taken[rr][cc] { return false }
            }
            return true
        }

        for (i, sub) in subviews.enumerated() {
            switch sub[TileRoleKey.self] {
            case .panel: panelIndex = i
            case .tile(let size, let open):
                if open { openIndex = i }
                let w = min(size.columns, columns), h = size.rows
                var r = 0
                var placed = false
                while !placed {
                    for c in 0..<columns where fits(r, c, w, h) {
                        while taken.count < r + h { taken.append(Array(repeating: false, count: columns)) }
                        for rr in r..<(r + h) { for cc in c..<(c + w) { taken[rr][cc] = true } }
                        cells[i] = Cell(row: r, col: c, w: w, h: h)
                        placed = true
                        break
                    }
                    r += 1
                }
            }
        }

        // The panel goes under the band of rows its tile shares with taller neighbours.
        var bandEnd = -1
        if let open = openIndex, let cell = cells[open] {
            bandEnd = cell.row + cell.h - 1
            var grew = true
            while grew {
                grew = false
                for c in cells.values where c.row <= bandEnd && c.row + c.h - 1 > bandEnd {
                    bandEnd = c.row + c.h - 1
                    grew = true
                }
            }
        }

        var panelHeight: CGFloat = 0
        if bandEnd >= 0, let p = panelIndex {
            panelHeight = subviews[p].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        let shift = bandEnd >= 0 && panelIndex != nil ? panelHeight + spacing : 0

        var plan = Plan()
        for (i, c) in cells {
            let x = CGFloat(c.col) * (column + spacing)
            var y = CGFloat(c.row) * (rowHeight + spacing)
            if bandEnd >= 0 && c.row > bandEnd { y += shift }
            let w = CGFloat(c.w) * column + CGFloat(c.w - 1) * spacing
            let h = CGFloat(c.h) * rowHeight + CGFloat(c.h - 1) * spacing
            plan.frames[i] = CGRect(x: x, y: y, width: w, height: h)
        }
        let rows = taken.count
        plan.height = (rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * spacing) + shift

        if bandEnd >= 0, let p = panelIndex, let open = openIndex, let tile = plan.frames[open] {
            let top = CGFloat(bandEnd + 1) * (rowHeight + spacing)
            plan.frames[p] = CGRect(x: 0, y: top, width: width, height: panelHeight)
            _ = tile
        }
        return plan
    }
}

// MARK: - Earl's plan

/// Earl's plan at a glance: every step a mark and a few words, along a
/// thread from before the call to after it. Pointing at a step lights up its
/// tile; clicking it opens the tile.
struct EarlPlan: View {
    let lines: [PlanLine]
    var focus: SettingsCapability?
    /// Narrow pages: the steps flow in rows instead of a column.
    var compact = false
    let pick: (SettingsCapability) -> Void
    var hover: (SettingsCapability?) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 22) {
            HStack(spacing: 12) {
                EarlAvatar(size: 34)
                Text("Here's the plan.")
                    .font(.earlVoice(size: 22))
                    .foregroundStyle(Paper.ink)
            }
            ForEach(SettingsPhase.allCases) { phase in
                let mine = lines.filter { $0.capability.phase == phase }
                if !mine.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(phase.title)
                            .font(.paperTitle(size: 16))
                            .foregroundStyle(Paper.ink)
                        if compact {
                            WrapLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(mine) { PlanStep(line: $0, focus: focus, compact: true, pick: pick, hover: hover) }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(mine) { PlanStep(line: $0, focus: focus, pick: pick, hover: hover) }
                            }
                        }
                    }
                }
            }
        }
        .animation(SettingsMotion.quick, value: focus)
        .animation(SettingsMotion.open, value: lines.map(\.id))
    }
}

private struct PlanStep: View {
    let line: PlanLine
    let focus: SettingsCapability?
    var compact = false
    let pick: (SettingsCapability) -> Void
    let hover: (SettingsCapability?) -> Void
    @State private var hovering = false

    var body: some View {
        let focused = focus == line.capability || hovering
        HStack(spacing: compact ? 8 : 12) {
            Image(systemName: line.needsYou ? "exclamationmark.triangle.fill" : line.symbol ?? line.capability.symbol)
                .font(.system(size: compact ? 14 : 18, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(line.needsYou ? Paper.error : line.on ? Paper.ink : Paper.inkMuted)
                .frame(width: compact ? 22 : 28, height: compact ? 22 : 30)
            Text(line.text)
                .font(.system(size: 15, weight: line.on ? .medium : .regular))
                .foregroundStyle(line.needsYou ? Paper.error : line.on ? Paper.ink : Paper.inkMuted)
                .fixedSize(horizontal: compact, vertical: true)
            if !compact { Spacer(minLength: 0) }
        }
        .padding(.vertical, compact ? 4 : 3)
        .padding(.leading, compact ? 4 : 0)
        .padding(.trailing, compact ? 12 : 6)
        .background {
            if focused || compact {
                Capsule().fill(focused ? Paper.paperSoft : Paper.card)
                    .overlay { if compact { Capsule().strokeBorder(focused ? Paper.ink.opacity(0.4) : Paper.hairline) } }
                    .padding(.leading, compact ? 0 : -4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { pick(line.capability) }
        .onHover { inside in
            hovering = inside
            hover(inside ? line.capability : nil)
        }
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens \(line.capability.title)")
    }
}

// MARK: - Environment

private struct SettingsDetailKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Inside an open Settings panel: cards drop their own chrome.
    var settingsDetail: Bool {
        get { self[SettingsDetailKey.self] }
        set { self[SettingsDetailKey.self] = newValue }
    }
}
