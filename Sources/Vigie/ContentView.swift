import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage("zoom") private var zoom = 1.0
    @AppStorage("selectedDrive") private var selected = ""
    @AppStorage("detailTab") private var tab = "attributes"
    /// Identifiers of the drives whose partitions are shown, separated by commas.
    @AppStorage("expandedDrives") private var expandedList = ""
    /// What the sidebar lists first: "drives", or "volumes" with the drives behind each.
    @AppStorage("sidebarMode") private var mode = "drives"
    /// Width of the sidebar at zoom 1, set by dragging its right edge.
    @AppStorage("sidebarWidth") private var sidebarWidth = 280.0
    /// Width of the window's content, so the sidebar never leaves the detail too narrow.
    @State private var totalWidth = 0.0

    /// Widest the sidebar may be at zoom 1 in a window this wide.
    private var sidebarLimit: Double {
        totalWidth > 0 ? max(SidebarResizer.range.lowerBound, totalWidth / zoom - 480) : SidebarResizer.range.upperBound
    }
    /// Width the sidebar is drawn at: the chosen one, narrowed while the window is too small for it.
    private var shownSidebarWidth: Double { min(sidebarWidth, sidebarLimit) }

    private var expanded: Set<String> { Set(expandedList.split(separator: ",").map(String.init)) }

    private func toggle(_ id: String) {
        var set = expanded
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        expandedList = set.sorted().joined(separator: ",")
    }

    private var z: Z { Z(k: zoom) }

    private var currentRaid: RaidVolume? {
        store.raids.first { $0.key == selected }
    }

    private var current: Drive? {
        if currentRaid != nil { return nil }
        return store.drives.first { $0.id == selected } ?? store.drives.first
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: z(shownSidebarWidth))
            SidebarResizer(width: $sidebarWidth, shown: shownSidebarWidth, limit: sidebarLimit, zoom: zoom).zIndex(1)
            Group {
                if let r = currentRaid {
                    RaidDetail(raid: r, drives: store.drives, events: store.events.filter { $0.driveID == r.key }, log: store.raidLog,
                               tab: $tab, select: { selected = $0 })
                } else if let d = current {
                    DriveDetail(drive: d, tab: $tab, events: store.events.filter { $0.driveID == d.id })
                } else {
                    empty
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { totalWidth = g.size.width }
                .onChange(of: g.size.width) { _, w in totalWidth = w }
        })
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    openWindow(id: "about")
                } label: {
                    HStack(spacing: z(6)) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .frame(width: z(22), height: z(22))
                        Text("Vigie").font(z.font(14, .semibold))
                    }
                }
                .buttonStyle(.plain)
                .help(L("À propos de Vigie"))
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Spacer()
                Button {
                    if let d = current {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.report(for: d), forType: .string)
                    }
                } label: {
                    Label(L("Copier le rapport"), systemImage: "doc.on.doc")
                }
                .help(L("Copier le rapport du disque sélectionné"))
                .disabled(current == nil)

                Button {
                    store.refresh()
                } label: {
                    Label(L("Actualiser"), systemImage: "arrow.clockwise")
                }
                .help(L("Relever tous les disques maintenant"))
                .disabled(store.refreshing)
            }
        }
        .background(WindowAccessor { window in
            window.titleVisibility = .hidden
            if Prefs.demo {
                // Always the same size for screenshots; the real window's frame is left alone.
                let k = max(1, UserDefaults.standard.double(forKey: "zoom"))
                window.setContentSize(NSSize(width: 1040 * k, height: 648 * k))
                window.center()
            } else {
                window.setFrameAutosaveName("VigieMain")
                // No session restoration: macOS would keep a snapshot of the
                // window (11 MB at this size) on top of the frame saved above.
                window.isRestorable = false
                // `-closeWindowAfter 20` closes the window by itself, to measure what closing gives back.
                let delay = UserDefaults.standard.double(forKey: "closeWindowAfter")
                if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { window.close() } }
            }
        })
        .onAppear {
            // Screenshots of the demonstration mode are taken on an active window.
            if Prefs.demo { NSApp.activate(ignoringOtherApps: true) }
            // A background reading skipped SoftRAID's details: fetch them now that there is a window.
            if !store.lastFull { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { store.refresh() } }
            if UserDefaults.standard.bool(forKey: "showAbout") { openWindow(id: "about") }
            if UserDefaults.standard.bool(forKey: "showSettings") { openSettings() }
        }
    }

    // MARK: Sidebar

    /// Drives first: RAID volumes, then every drive with its partitions.
    @ViewBuilder private var driveList: some View {
        if !store.raids.isEmpty {
            sectionTitle(L("Volumes RAID"), first: true)
            ForEach(store.raids) { r in
                let open = expanded.contains(r.key)
                RaidRow(raid: r, selected: r.key == selected, expanded: open, z: z) { toggle(r.key) }
                    .contentShape(Rectangle())
                    .onTapGesture { selected = r.key }
                if open {
                    ForEach(r.partitions, id: \.self) { p in
                        PartitionRow(partition: p, z: z)
                    }
                }
            }
        }
        if !store.drives.isEmpty {
            sectionTitle(L("Disques"), first: store.raids.isEmpty)
        }
        ForEach(store.drives) { d in
            let open = expanded.contains(d.id)
            DriveRow(drive: d, selected: d.id == current?.id, expanded: open, z: z) { toggle(d.id) }
                .contentShape(Rectangle())
                .onTapGesture { selected = d.id }
            if open {
                ForEach(d.partitions, id: \.self) { p in
                    PartitionRow(partition: p, z: z)
                }
                if d.partitions.isEmpty {
                    Text(L("Aucune partition"))
                        .font(z.font(11))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, z(52))
                }
            }
        }
    }

    /// Volumes first: every mounted volume with the drives it lives on, then
    /// the drives that hold no mounted volume.
    @ViewBuilder private var volumeList: some View {
        let volumes = store.volumes
        if !volumes.isEmpty {
            sectionTitle(L("Volumes logiques"), first: true)
        }
        ForEach(volumes) { v in
            VolumeRow(volume: v, selected: v.raidKey != nil && v.raidKey == selected, z: z)
                .contentShape(Rectangle())
                .onTapGesture { if let key = v.raidKey ?? v.driveIDs.first { selected = key } }
            ForEach(v.driveIDs, id: \.self) { id in
                if let d = store.drives.first(where: { $0.id == id }) {
                    VolumeDriveRow(drive: d, selected: d.id == current?.id, z: z)
                        .contentShape(Rectangle())
                        .onTapGesture { selected = d.id }
                }
            }
        }
        let used = Set(volumes.flatMap(\.driveIDs))
        let others = store.drives.filter { !used.contains($0.id) }
        if !others.isEmpty {
            sectionTitle(L("Disques sans volume monté"), first: volumes.isEmpty)
            ForEach(others) { d in
                VolumeDriveRow(drive: d, selected: d.id == current?.id, z: z)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = d.id }
            }
        }
    }

    private func sectionTitle(_ title: String, first: Bool) -> some View {
        Text(title)
            .font(z.font(11, .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, z(8))
            .padding(.top, first ? z(2) : z(10))
            .padding(.bottom, z(2))
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            if !store.drives.isEmpty {
                Picker("", selection: $mode) {
                    Text(L("Disques")).tag("drives")
                    Text(L("Volumes")).tag("volumes")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(zoom > 1.25 ? .regular : .small)
                .help(L("Lister les disques, ou les volumes logiques avec les disques qui les portent"))
                .padding(.horizontal, z(10))
                .padding(.top, z(8))
            }
            ScrollView {
                VStack(spacing: z(2)) {
                    if mode == "volumes" {
                        volumeList
                    } else {
                        driveList
                    }
                }
                .padding(z(8))
            }
            Divider()
            VStack(alignment: .leading, spacing: z(2)) {
                Text(L("%d disques · %d événements · %@", store.drives.count, store.events.count, Fmt.capacity(store.journalBytes)))
                if let t = store.lastRefresh {
                    let time = t.formatted(date: .omitted, time: .shortened)
                    if let d = store.lastDuration {
                        Text(L("Relevé à %@ en %@ s", time, d.formatted(.number.precision(.fractionLength(1)))))
                    } else {
                        Text(L("Relevé à %@", time))
                    }
                }
            }
            .font(z.font(11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, z(12))
            .padding(.vertical, z(8))
        }
        .background(.regularMaterial)
    }

    private var empty: some View {
        VStack(spacing: z(10)) {
            Image(systemName: "internaldrive")
                .font(.system(size: z(44)))
                .foregroundStyle(.tertiary)
            Text(L("Aucun disque détecté"))
                .font(z.font(17, .semibold))
            Text(L("Branchez un disque : il apparaîtra ici tout seul."))
                .font(z.font(13))
                .foregroundStyle(.secondary)
        }
    }
}

/// A partition or volume, shown under its drive when the drive is unfolded.
struct PartitionRow: View {
    let partition: Partition
    let z: Z

    var body: some View {
        HStack(spacing: z(7)) {
            Image(systemName: partition.level > 1 ? "cube" : "rectangle.split.3x1")
                .font(.system(size: z(11)))
                .foregroundStyle(.secondary)
                .frame(width: z(16))
            VStack(alignment: .leading, spacing: z(1)) {
                Text(partition.name)
                    .font(z.font(12, partition.mounted ? .medium : .regular))
                    .foregroundStyle(partition.mounted ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([partition.bsdName, partition.kind == partition.name ? "" : partition.kind, Fmt.capacity(partition.size)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(z.mono(10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, z(30 + 16 * CGFloat(partition.level - 1)))
        .padding(.trailing, z(8))
        .padding(.vertical, z(2))
        .help(partition.mounted ? L("Volume monté") : L("Non monté"))
    }
}

struct DriveRow: View {
    let drive: Drive
    let selected: Bool
    let expanded: Bool
    let z: Z
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: z(6)) {
            Button(action: toggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: z(9), weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .foregroundStyle(selected ? .white : .secondary)
                    .frame(width: z(14), height: z(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? L("Masquer les partitions") : L("Afficher les partitions"))
            Image(systemName: drive.symbol)
                .font(.system(size: z(20)))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(width: z(28))
            VStack(alignment: .leading, spacing: z(2)) {
                Text(drive.model)
                    .font(z.font(13, .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(z.mono(11))
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: drive.health.symbol)
                .font(.system(size: z(14)))
                .foregroundStyle(selected ? .white : drive.health.color)
                .help(drive.health.label)
        }
        .padding(.leading, z(3))
        .padding(.trailing, z(8))
        .padding(.vertical, z(6))
        .foregroundStyle(selected ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: z(7)).fill(selected ? Color.accentColor : .clear))
    }

    private var subtitle: String {
        var parts = [Fmt.capacity(drive.capacity)]
        if let t = drive.temperature { parts.append(Fmt.temperature(t)) }
        if let v = drive.volumes.first { parts.append(v) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Detail

struct DriveDetail: View {
    let drive: Drive
    @Binding var tab: String
    let events: [JournalEvent]
    @AppStorage("zoom") private var zoom = 1.0

    private var z: Z { Z(k: zoom) }

    var body: some View {
        VStack(alignment: .leading, spacing: z(14)) {
            header
            if drive.kind == .none || drive.readError != nil {
                unavailable
                Spacer()
            } else {
                tiles
                if !drive.issues.isEmpty { issues }
                Picker("", selection: $tab) {
                    Text(L("Attributs (%d)", drive.attributes.count)).tag("attributes")
                    Text(L("Journal (%d)", events.count)).tag("journal")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: z(300))
                .controlSize(zoom > 1.25 ? .large : .regular)

                if tab == "journal" {
                    journal
                } else {
                    AttributeTable(rows: drive.attributes, nvme: drive.kind == .nvme, zoom: zoom)
                        .id(drive.kind)
                        .clipShape(RoundedRectangle(cornerRadius: z(8)))
                        .overlay(RoundedRectangle(cornerRadius: z(8)).stroke(.separator))
                }
            }
        }
        .padding(z(18))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: z(14)) {
            Image(systemName: drive.health.symbol)
                .font(.system(size: z(40)))
                .foregroundStyle(drive.health.color)
            VStack(alignment: .leading, spacing: z(3)) {
                Text(drive.model)
                    .font(z.font(20, .semibold))
                    .textSelection(.enabled)
                Text(drive.health == .unknown ? L("État inconnu") : L("État : %@", drive.health.label))
                    .font(z.font(13, .medium))
                    .foregroundStyle(drive.health.color)
                Text(details)
                    .font(z.font(12))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if !drive.volumes.isEmpty {
                    Text(L("Volumes : %@", drive.volumes.joined(separator: ", ")))
                        .font(z.font(12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
        }
    }

    private var details: String {
        var parts = [Fmt.capacity(drive.capacity), drive.typeLabel, drive.interfaceLabel, drive.bsdName]
        if !drive.serial.isEmpty { parts.append(L("n° de série %@", drive.serial)) }
        if !drive.firmware.isEmpty { parts.append(L("micrologiciel %@", drive.firmware)) }
        return parts.joined(separator: " · ")
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: z(6)) {
            Text(L("Données SMART indisponibles"))
                .font(z.font(14, .semibold))
            Text(drive.readError.map { L("La lecture a échoué (%@).", $0) }
                 ?? L("Ce disque n'expose pas ses données SMART à macOS. C'est le cas de la plupart des boîtiers USB ; en Thunderbolt ou en interne, elles sont lues directement."))
                .font(z.font(13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(z(14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: z(10)).fill(.quaternary.opacity(0.5)))
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: z(108)), spacing: z(10))], spacing: z(10)) {
            if let s = drive.score {
                Tile(title: L("Santé"), value: "\(s) %", fraction: Double(s) / 100, color: drive.health.color, z: z)
            }
            if let life = drive.lifeLeft {
                Tile(title: L("Durée de vie restante"), value: "\(life) %", fraction: Double(life) / 100,
                     color: life > 20 ? .green : (life > 5 ? .orange : .red), z: z)
            }
            if let t = drive.temperature {
                let limit = drive.solidState ? HealthRules.ssdWarmLimit : HealthRules.hddWarmLimit
                Tile(title: L("Température"), value: Fmt.temperature(t), fraction: nil,
                     color: t >= limit ? .orange : .primary, z: z)
            }
            if let h = drive.powerOnHours {
                Tile(title: L("Fonctionnement"), value: Fmt.duration(h), fraction: nil, color: .primary, z: z)
            }
            if let c = drive.powerCycles {
                Tile(title: L("Cycles d'alimentation"), value: Fmt.number(c), fraction: nil, color: .primary, z: z)
            }
            if let w = drive.bytesWritten, w > 0 {
                Tile(title: L("Total écrit"), value: Fmt.bytes(w), fraction: nil, color: .primary, z: z)
            }
        }
    }

    private var issues: some View {
        VStack(alignment: .leading, spacing: z(4)) {
            ForEach(drive.issues, id: \.self) { issue in
                Label(issue, systemImage: "exclamationmark.triangle.fill")
                    .font(z.font(12))
                    .symbolRenderingMode(.multicolor)
            }
        }
        .padding(z(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: z(8)).fill(drive.health.color.opacity(0.12)))
    }

    private var journal: some View {
        JournalList(events: events, z: z)
    }
}

struct Tile: View {
    let title: String
    let value: String
    let fraction: Double?
    let color: Color
    let z: Z

    var body: some View {
        VStack(alignment: .leading, spacing: z(4)) {
            Text(title)
                .font(z.font(11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(z.mono(17, .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let fraction {
                ProgressView(value: max(0, min(1, fraction)))
                    .tint(color)
                    .scaleEffect(x: 1, y: zoom, anchor: .center)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(z(10))
        .frame(maxWidth: .infinity, minHeight: z(64), alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: z(8)).fill(.quaternary.opacity(0.5)))
    }

    private var zoom: CGFloat { z.k }
}

/// Gives access to the NSWindow that hosts a SwiftUI view.
struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { configure(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The line between the sidebar and the detail, which can be dragged to resize
/// the sidebar. Double-click puts back the default width.
struct SidebarResizer: View {
    @Binding var width: Double
    /// Width the sidebar is drawn at, and the widest the window allows.
    let shown: Double
    let limit: Double
    let zoom: Double
    static let range = 220.0...640.0
    static let standard = 280.0
    @State private var start: Double?
    @State private var hovering = false
    @State private var cursorShown = false

    var body: some View {
        Divider()
            .overlay(
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        updateCursor()
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                if start == nil { start = shown; updateCursor() }
                                let w = (start ?? shown) + value.translation.width / zoom
                                width = min(max(w, Self.range.lowerBound), min(Self.range.upperBound, limit))
                            }
                            .onEnded { _ in
                                start = nil
                                updateCursor()
                            }
                    )
                    .onTapGesture(count: 2) { width = Self.standard }
            )
            .onDisappear {
                hovering = false
                start = nil
                updateCursor()
            }
    }

    /// Shows the resize cursor while the pointer is over the edge or a drag is
    /// going on (the pointer can leave the thin edge mid-drag), with exactly one
    /// push for each pop so the cursor never stays stuck.
    private func updateCursor() {
        let wanted = hovering || start != nil
        if wanted && !cursorShown {
            NSCursor.resizeLeftRight.push()
            cursorShown = true
        } else if !wanted && cursorShown {
            NSCursor.pop()
            cursorShown = false
        }
    }
}
