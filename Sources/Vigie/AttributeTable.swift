import AppKit
import SwiftUI

/// The attribute table: an NSTableView, so that columns are sortable and their
/// widths are remembered from one launch to the next.
struct AttributeTable: NSViewRepresentable {
    let rows: [SmartAttribute]
    let nvme: Bool
    let zoom: Double

    private struct Column {
        let id: String
        let title: String
        let width: CGFloat
        let numeric: Bool
    }

    private var columns: [Column] {
        if nvme {
            return [
                Column(id: "status", title: L("État"), width: 118, numeric: false),
                Column(id: "name", title: L("Attribut"), width: 330, numeric: false),
                Column(id: "raw", title: L("Valeur"), width: 200, numeric: true),
            ]
        }
        return [
            Column(id: "status", title: L("État"), width: 118, numeric: false),
            Column(id: "id", title: "ID", width: 30, numeric: true),
            Column(id: "name", title: L("Attribut"), width: 214, numeric: false),
            Column(id: "value", title: L("Valeur"), width: 48, numeric: true),
            Column(id: "worst", title: L("Pire"), width: 48, numeric: true),
            Column(id: "threshold", title: L("Seuil"), width: 64, numeric: true),
            Column(id: "raw", title: L("Donnée brute"), width: 126, numeric: true),
        ]
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .plain
        table.intercellSpacing = NSSize(width: 8, height: 0)
        for c in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            col.title = c.title
            col.width = c.width * zoom
            col.minWidth = 36
            col.headerCell.alignment = c.numeric ? .right : .left
            col.sortDescriptorPrototype = NSSortDescriptor(key: c.id, ascending: true)
            table.addTableColumn(col)
        }
        // Set once the columns exist: restores the widths saved last time.
        // The demonstration mode neither reads nor writes them.
        if !Prefs.demo {
            let name = nvme ? "VigieAttributesNVMe" : "VigieAttributesATA"
            context.coordinator.zoomKey = name + "Zoom"
            table.autosaveName = name
            table.autosaveTableColumns = true
            // Saved widths are those of the zoom in use when they were saved.
            let saved = UserDefaults.standard.double(forKey: name + "Zoom")
            context.coordinator.widthZoom = saved > 0 ? saved : zoom
        } else {
            context.coordinator.widthZoom = zoom
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        guard let table = c.table else { return }
        if abs(c.widthZoom - zoom) > 0.001 {
            for col in table.tableColumns { col.width = col.width * zoom / c.widthZoom }
            c.widthZoom = zoom
        }
        if let key = c.zoomKey { UserDefaults.standard.set(zoom, forKey: key) }
        c.zoom = zoom
        c.source = rows
        c.sort()
        table.rowHeight = 22 * zoom
        for col in table.tableColumns {
            col.headerCell.font = .systemFont(ofSize: 11 * zoom)
        }
        table.headerView?.frame.size.height = 24 * zoom
        table.reloadData()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: NSTableView?
        var source: [SmartAttribute] = []
        var shown: [SmartAttribute] = []
        var zoom = 1.0
        /// Zoom the current column widths correspond to.
        var widthZoom = 1.0
        var zoomKey: String?

        func sort() {
            guard let d = table?.sortDescriptors.first, let key = d.key else {
                shown = source
                return
            }
            let sorted = source.sorted { a, b in
                switch key {
                case "status": return a.status < b.status
                case "name": return a.name.localizedStandardCompare(b.name) == .orderedAscending
                case "value": return (a.value ?? 0) < (b.value ?? 0)
                case "worst": return (a.worst ?? 0) < (b.worst ?? 0)
                case "threshold": return (a.threshold ?? 0) < (b.threshold ?? 0)
                case "raw": return a.raw < b.raw
                default: return a.id < b.id
                }
            }
            shown = d.ascending ? sorted : sorted.reversed()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            sort()
            tableView.reloadData()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let column = tableColumn, row < shown.count else { return nil }
            let a = shown[row]
            let id = column.identifier

            let cell: NSTableCellView
            if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTableCellView {
                cell = reused
            } else {
                cell = NSTableCellView()
                cell.identifier = id
                let field = NSTextField(labelWithString: "")
                field.translatesAutoresizingMaskIntoConstraints = false
                field.lineBreakMode = .byTruncatingTail
                cell.addSubview(field)
                cell.textField = field
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                    field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
            }
            guard let field = cell.textField else { return cell }

            let size = 12 * zoom
            var text = ""
            var numeric = true
            field.textColor = .labelColor
            switch id.rawValue {
            case "status":
                text = "● " + a.status.label
                field.textColor = a.status.nsColor
                numeric = false
            case "id": text = String(a.id)
            case "name":
                text = a.name
                numeric = false
            case "value": text = a.value.map(String.init) ?? "—"
            case "worst": text = a.worst.map(String.init) ?? "—"
            case "threshold": text = a.threshold.map(String.init) ?? "—"
            default: text = a.rawText
            }
            field.stringValue = text
            field.alignment = numeric ? .right : .left
            field.font = numeric ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
            field.toolTip = text
            return cell
        }
    }
}
