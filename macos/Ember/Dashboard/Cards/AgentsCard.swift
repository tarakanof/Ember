import SwiftUI
import EmberKit

struct AgentsCard: View {
    let snapshot: Loadable<Snapshot>
    var now = Date()

    private func height(_ table: Loadable<AgentsTable>) -> CGFloat {
        guard let n = (table.value ?? (table.isLoading ? Self.placeholder : nil))?.rows.count, n > 0 else {
            return DashboardCardHeight.standard
        }
        return min(DashboardCardHeight.wide, 96 + CGFloat(n) * 28)
    }

    private static let placeholder = AgentsTable(sessions: DashboardPlaceholders.snapshot.sessions)

    var body: some View {
        let table = snapshot.map { AgentsTable(sessions: $0.sessions) }
        DashboardCard(title: "Agents", systemImage: "sparkles", height: height(table)) {
            FeedStateView(feed: table, placeholder: Self.placeholder, isEmpty: \.isEmpty,
                          emptyTitle: "No active sessions", emptySymbol: "sparkles") { t in
                SessionsTable(rows: t.rows, now: now)
            }
        } accessory: {
            if let t = table.value, !t.isEmpty {
                Text("\(t.running) running · \(t.waiting) waiting")
            }
        }
    }
}

private struct SessionsTable: NSViewRepresentable {
    let rows: [AgentsTable.Row]
    let now: Date

    enum Column: String, CaseIterable {
        case source, tool, state, activity, context, rate, updated

        var layout: (title: String, min: CGFloat, ideal: CGFloat, max: CGFloat) {
            switch self {
            case .source: (String(localized: "Source"), 44, 56, 110)
            case .tool: (String(localized: "Tool"), 48, 58, 90)
            case .state: (String(localized: "State"), 70, 80, 100)
            case .activity: (String(localized: "Activity"), 90, 170, .greatestFiniteMagnitude)
            case .context: (String(localized: "Context"), 70, 82, 120)
            case .rate: (String(localized: "5h"), 34, 40, 56)
            case .updated: (String(localized: "Updated"), 60, 76, 100)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        let table = NSTableView()
        table.style = .inset
        table.rowHeight = 24
        table.backgroundColor = .clear
        table.allowsColumnReordering = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityLabel(String(localized: "Agent sessions"))
        for field in Column.allCases {
            let layout = field.layout
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(field.rawValue))
            column.title = layout.title
            column.minWidth = layout.min
            column.maxWidth = layout.max
            column.width = layout.ideal
            table.addTableColumn(column)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let model = context.coordinator
        guard model.rows != rows || model.now != now else { return }
        model.rows = rows
        model.now = now
        table.reloadData()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var rows: [AgentsTable.Row] = []
        var now = Date.distantPast

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let id = column?.identifier, let field = Column(rawValue: id.rawValue) else { return nil }
            let cell = table.makeView(withIdentifier: id, owner: self) as? SessionCell ?? SessionCell()
            cell.identifier = id
            cell.configure(field, session: rows[row].session, now: now)
            return cell
        }
    }
}

private final class SessionCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private var dot: NSColor?
    private var percent: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        textField = label
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ field: SessionsTable.Column, session: Session, now: Date) {
        dot = nil
        percent = nil
        toolTip = nil
        label.textColor = .labelColor
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        switch field {
        case .source:
            dot = session.sourceColor.map { NSColor(EmberColors.hex($0, fallback: .secondary)) }
            label.stringValue = session.source.isEmpty ? "—" : session.source
        case .tool:
            label.stringValue = String(localized: AppNames.display(session.tool))
        case .state:
            dot = NSColor(EmberColors.state(session.stateEnum))
            label.stringValue = String(localized: session.stateEnum.displayName)
        case .activity:
            let presentation = SessionPresentation(session)
            label.stringValue = presentation.subtitle(maxLength: 120) ?? "—"
            label.textColor = .secondaryLabelColor
            toolTip = presentation.subtitle(maxLength: 400)
        case .context, .rate, .updated:
            label.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            if field == .context {
                percent = session.contextPct
                label.stringValue = percent.map { Percent.text(Double($0)) } ?? "—"
            } else {
                label.textColor = .secondaryLabelColor
                label.stringValue = field == .rate
                    ? session.rateWindowPct.map { Percent.text(Double($0)) } ?? "—"
                    : RelativeText.short(session.updatedAt, now: now)
            }
        }
        needsLayout = true
        needsDisplay = true
    }

    private var barWidth: CGFloat { min(36, max(0, bounds.width - label.intrinsicContentSize.width - 6)) }

    override func layout() {
        super.layout()
        let x: CGFloat = dot != nil ? 14 : percent != nil ? barWidth + 6 : 0
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: x, y: floor(bounds.midY - height / 2), width: max(0, bounds.width - x), height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let dot {
            dot.setFill()
            NSBezierPath(ovalIn: NSRect(x: 0, y: bounds.midY - 4, width: 8, height: 8)).fill()
        }
        if let percent, barWidth > 0 {
            var bar = NSRect(x: 0, y: bounds.midY - 2, width: barWidth, height: 4)
            NSColor.quaternaryLabelColor.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
            bar.size.width *= CGFloat(min(100, max(0, percent))) / 100
            (percent >= 80 ? NSColor.systemOrange : NSColor.controlAccentColor).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
        }
    }
}

enum RelativeText {
    static func short(_ date: Date, now: Date) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return String(localized: "just now") }
        return Duration.seconds(s).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 1))
    }
}
