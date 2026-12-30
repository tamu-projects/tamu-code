import AppKit
import TamuCore

/// Shows a CSV file as a table: the preview of the text in the editor. The first line gives the titles of the
/// columns. A table that was cut at the limits says so below it.
@MainActor
final class TableViewer: NSObject, PreviewViewer, NSTableViewDataSource, NSTableViewDelegate {
    private static let cellID = NSUserInterfaceItemIdentifier("cell")

    private let box = NSView()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let notice = NSTextField(labelWithString: "")
    private var bottomWithoutNotice: NSLayoutConstraint?
    private var bottomAboveNotice: NSLayoutConstraint?
    private(set) var table = CSVTable("")

    var view: NSView { box }
    var columnTitles: [String] { tableView.tableColumns.map(\.title) }
    /// What is said below the table; nil when the whole table is shown
    var noticeText: String? { notice.isHidden ? nil : notice.stringValue }

    override init() {
        super.init()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.gridStyleMask = .solidVerticalGridLineMask
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.allowsColumnReordering = false
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        notice.textColor = .secondaryLabelColor
        notice.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        notice.lineBreakMode = .byTruncatingTail
        notice.isHidden = true

        for view in [scrollView, notice] {
            view.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(view)
        }
        let bottomWithoutNotice = scrollView.bottomAnchor.constraint(equalTo: box.bottomAnchor)
        let bottomAboveNotice = scrollView.bottomAnchor.constraint(equalTo: notice.topAnchor, constant: -4)
        self.bottomWithoutNotice = bottomWithoutNotice
        self.bottomAboveNotice = bottomAboveNotice
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: box.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            notice.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            notice.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -8),
            notice.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -4),
            bottomWithoutNotice,
        ])
    }

    func show(_ content: PreviewContent, language: AppLanguage) {
        guard case .table(let new) = content else { return }
        let columnsChanged = new.columnCount != table.columnCount || new.header != table.header
        table = new
        if columnsChanged { rebuildColumns() }
        tableView.reloadData()

        notice.stringValue = String(format: L10n.string(.tableTruncated, language), CSVTable.maxRows, CSVTable.maxColumns)
        notice.isHidden = !new.truncated
        bottomWithoutNotice?.isActive = !new.truncated
        bottomAboveNotice?.isActive = new.truncated
    }

    private func rebuildColumns() {
        for column in tableView.tableColumns { tableView.removeTableColumn(column) }
        for index in 0..<table.columnCount {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(index)))
            column.title = index < table.header.count ? table.header[index] : ""
            column.width = 140
            column.minWidth = 40
            tableView.addTableColumn(column)
        }
    }

    // MARK: - NSTableViewDataSource, NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int { table.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, let column = Int(tableColumn.identifier.rawValue), row < table.rows.count else { return nil }
        let cell = tableView.makeView(withIdentifier: Self.cellID, owner: nil) as? NSTableCellView ?? Self.makeCell()
        cell.textField?.stringValue = text(row: row, column: column)
        return cell
    }

    /// What the cell at a row and column shows. A row that is shorter than the table is wide ends in empty cells.
    func text(row: Int, column: Int) -> String {
        let cells = table.rows[row]
        return column < cells.count ? cells[column] : ""
    }

    private static func makeCell() -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = cellID
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true // a cell with line breaks shows on one line
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
