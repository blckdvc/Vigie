import Foundation
import SwiftUI

struct RaidMember: Hashable {
    var bsdName: String
    var role = ""
    /// SoftRAID's own counters for this disk, when its tool is consulted.
    var ios: UInt64?
    var ioErrors: UInt64?
}

/// One line of SoftRAID's own log.
struct RaidLogLine: Identifiable, Hashable {
    let id: Int
    let date: Date?
    let source: String
    let text: String

    /// A line worth a second look: an error, a failure, a degraded volume.
    var alarming: Bool {
        let t = text.lowercased()
        if t.contains("successfully") || t.contains("no error") { return false }
        return ["error", "fail", "degraded", "missing", "out of sync", "removed"].contains { t.contains($0) }
    }
}

/// A SoftRAID volume, as the driver publishes it, completed by SoftRAID's own
/// command line tool when it is installed.
struct RaidVolume: Identifiable {
    var id: String
    var name = ""
    var bsdName = ""
    var mountpoint = ""
    var level = ""
    /// State as the tool words it, in lower case ("normal", "degraded"…).
    var state = ""
    var format = ""
    var total: Int64 = 0
    var free: Int64 = 0
    var created = ""
    var lastValidated = ""
    var ioErrors: UInt64 = 0
    /// Told by SoftRAID's tool only.
    var totalIOs: UInt64?
    var optimizedFor = ""
    var safeguard = ""
    var members: [RaidMember] = []
    /// What the volume holds, for the tree of the sidebar.
    var partitions: [Partition] = []
    /// Member disks seen at an earlier reading and no longer there.
    var missing = 0
    /// True when SoftRAID's tool gave the state and the validation date.
    var detailed = false

    /// Key of this volume in the sidebar selection and in the log.
    var key: String { "raid:" + id }

    var neverValidated: Bool { lastValidated.isEmpty || lastValidated.lowercased() == "never" }

    var health: Health {
        if state.isEmpty { return .unknown }
        if state.contains("fail") || state.contains("offline") || state.contains("missing") { return .failing }
        if state != "normal" || ioErrors > 0 { return .warning }
        return .good
    }

    var stateLabel: String {
        switch state {
        case "normal": return L("Normal")
        case "degraded": return L("Dégradé")
        case "rebuilding": return L("Reconstruction en cours")
        case "out of sync": return L("Désynchronisé")
        case "": return L("Inconnu")
        default: return state.prefix(1).uppercased() + state.dropFirst()
        }
    }

    var issues: [String] {
        var out: [String] = []
        if health != .good && health != .unknown && state != "normal" {
            out.append(L("Le volume n'est plus dans son état normal : %@.", stateLabel))
        }
        if missing > 0 { out.append(L("Disques membres manquants : %d", missing)) }
        if ioErrors > 0 { out.append(L("%@ : %@", L("Erreurs d'entrée/sortie"), Fmt.number(ioErrors))) }
        return out
    }
}

/// Reads SoftRAID volumes from the I/O Registry, which needs neither SoftRAID
/// nor administrator rights. As an option, when SoftRAID is installed, its
/// `softraidtool` adds what the driver does not publish: the exact state of
/// the volume, its last validation, its settings, the counters SoftRAID keeps
/// for each member disk and SoftRAID's log. Only its reading commands are
/// used (`info`, `showlog`); they need no administrator rights.
enum RaidReader {
    static let toolPaths = ["/usr/local/bin/softraidtool", "/Library/Application Support/SoftRAID/SoftRAIDTool"]

    static var tool: String? { toolPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// The option of the settings; on by default.
    static var enabled: Bool { Prefs.flag("useSoftRAID", default: true) }

    /// `full` adds the counters of each member disk and SoftRAID's log, which
    /// cost a process per disk: only worth it when the window is there to show them.
    static func readAll(full: Bool) -> (volumes: [RaidVolume], log: [RaidLogLine]) {
        var volumes = SmartReader.raidVolumes()
        guard !volumes.isEmpty, enabled, let tool else { return (volumes, []) }
        let described = parse(run(tool, ["volume", "all", "info"]))
        for i in volumes.indices {
            guard let t = described.first(where: { $0.id == volumes[i].id || $0.bsdName == volumes[i].bsdName }),
                  !t.state.isEmpty else { continue }
            volumes[i].state = t.state
            volumes[i].created = t.created
            volumes[i].lastValidated = t.lastValidated
            volumes[i].totalIOs = t.totalIOs
            volumes[i].optimizedFor = t.optimizedFor
            volumes[i].safeguard = t.safeguard
            volumes[i].ioErrors = max(volumes[i].ioErrors, t.ioErrors)
            volumes[i].detailed = true
            if volumes[i].free < 0 { volumes[i].free = t.free }
            if volumes[i].members.isEmpty { volumes[i].members = t.members }
            for m in volumes[i].members.indices {
                if let role = t.members.first(where: { $0.bsdName == volumes[i].members[m].bsdName })?.role {
                    volumes[i].members[m].role = role
                }
            }
        }
        guard full else { return (volumes, []) }
        // SoftRAID's counters for each member disk, all disks asked at once.
        let disks = Array(Set(volumes.filter(\.detailed).flatMap { $0.members.map(\.bsdName) }))
        var counters = [String: (UInt64?, UInt64?)]()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: disks.count) { i in
            let found = diskCounters(run(tool, ["disk", disks[i], "info"]))
            lock.lock(); counters[disks[i]] = found; lock.unlock()
        }
        for i in volumes.indices {
            for m in volumes[i].members.indices {
                guard let c = counters[volumes[i].members[m].bsdName] else { continue }
                volumes[i].members[m].ios = c.0
                volumes[i].members[m].ioErrors = c.1
            }
        }
        return (volumes, parseLog(run(tool, ["showlog"])))
    }

    private static func run(_ tool: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.environment = ["LANG": "C", "LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// The tool pads some lines with backspaces and other control characters.
    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map {
            String(String.UnicodeScalarView($0.unicodeScalars.filter { $0.value >= 32 }))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    /// "Total I/Os" and "Total I/O Errors" of a `disk <name> info` answer.
    static func diskCounters(_ text: String) -> (UInt64?, UInt64?) {
        var ios: UInt64?, errors: UInt64?
        for line in lines(text) {
            if line.hasPrefix("Total I/Os:") { ios = UInt64(line.filter(\.isNumber)) }
            if line.hasPrefix("Total I/O Errors:") { errors = UInt64(line.filter(\.isNumber)) }
        }
        return (ios, errors)
    }

    /// "2026.12.04 - 16:02:45 - SoftRAID Monitor: text", newest first, last 300 lines.
    static func parseLog(_ text: String) -> [RaidLogLine] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy.MM.dd HH:mm:ss"
        var out: [RaidLogLine] = []
        for (i, line) in lines(text).suffix(300).enumerated() {
            let parts = line.components(separatedBy: " - ")
            guard parts.count >= 3 else {
                out.append(RaidLogLine(id: i, date: nil, source: "", text: line))
                continue
            }
            var rest = parts[2...].joined(separator: " - ")
            var source = ""
            if let colon = rest.range(of: ": "), rest.hasPrefix("SoftRAID ") {
                source = String(rest[rest.index(rest.startIndex, offsetBy: 9)..<colon.lowerBound])
                rest = String(rest[colon.upperBound...])
            }
            out.append(RaidLogLine(id: i, date: format.date(from: parts[0] + " " + parts[1]), source: source, text: rest))
        }
        return out.reversed()
    }

    static func parse(_ text: String) -> [RaidVolume] {
        var out: [RaidVolume] = []
        var current: RaidVolume?
        var isSoftRAID = false
        var inMembers = false

        func close() {
            if let v = current, isSoftRAID { out.append(v) }
            current = nil; isSoftRAID = false; inMembers = false
        }

        for line in lines(text) {
            if line.hasPrefix("Info for \""), let end = line.lastIndex(of: "\"") {
                close()
                var v = RaidVolume(id: "")
                v.name = String(line[line.index(line.startIndex, offsetBy: 10)..<end])
                current = v
                continue
            }
            guard var v = current else { continue }
            defer { current = v }

            if line == "Volume is SoftRAID" { isSoftRAID = true; continue }
            if line.hasPrefix("Disks used for this volume") { inMembers = true; continue }
            if inMembers {
                guard line.hasPrefix("disk"), let open = line.firstIndex(of: "("), let shut = line.lastIndex(of: ")") else { continue }
                let bsd = String(line[..<open].split(separator: " ").first ?? "")
                let role = line[line.index(after: shut)...].trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\r"))
                v.members.append(RaidMember(bsdName: bsd, role: role))
                continue
            }
            guard let colon = line.range(of: ": ") else { continue }
            let key = String(line[..<colon.lowerBound])
            let value = line[colon.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " ,\t\r"))
            switch key {
            case "Mountpoint": v.mountpoint = value
            case "BSD disk": v.bsdName = value
            case "Total Bytes": v.total = bytes(value)
            case "Free Bytes": v.free = bytes(value)
            case "Volume format": v.format = value
            case "RAID level": v.level = value
            case "SoftRAID ID": v.id = value
            case "Created": v.created = value
            case "Last Validated": v.lastValidated = value
            case "Volume state": v.state = value.lowercased()
            case "Optimized for": v.optimizedFor = value
            case "Volume Safeguard": v.safeguard = value
            case "Total I/Os": v.totalIOs = UInt64(value.filter(\.isNumber))
            case "Total I/O Errors": v.ioErrors = UInt64(value.filter(\.isNumber)) ?? 0
            default: break
            }
            if v.id.isEmpty { v.id = v.bsdName }
        }
        close()
        return out
    }

    /// "21.8 TB (24,003,858,530,304)" → 24003858530304
    private static func bytes(_ value: String) -> Int64 {
        guard let open = value.firstIndex(of: "("), let shut = value.lastIndex(of: ")") else { return 0 }
        return Int64(value[open..<shut].filter(\.isNumber)) ?? 0
    }
}

// MARK: Views

struct RaidRow: View {
    let raid: RaidVolume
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
            .help(expanded ? L("Masquer les volumes") : L("Afficher les volumes"))
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: z(18)))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(width: z(28))
            VStack(alignment: .leading, spacing: z(2)) {
                Text(raid.name)
                    .font(z.font(13, .medium))
                    .lineLimit(1)
                Text([raid.level, Fmt.capacity(raid.total), L("%d disques", raid.members.count)].joined(separator: " · "))
                    .font(z.mono(11))
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: raid.health.symbol)
                .font(.system(size: z(14)))
                .foregroundStyle(selected ? .white : raid.health.color)
                .help(raid.health.label)
        }
        .padding(.leading, z(3))
        .padding(.trailing, z(8))
        .padding(.vertical, z(6))
        .foregroundStyle(selected ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: z(7)).fill(selected ? Color.accentColor : .clear))
    }
}

struct RaidDetail: View {
    let raid: RaidVolume
    let drives: [Drive]
    let events: [JournalEvent]
    let log: [RaidLogLine]
    @Binding var tab: String
    let select: (String) -> Void
    @AppStorage("zoom") private var zoom = 1.0

    private var z: Z { Z(k: zoom) }

    var body: some View {
        VStack(alignment: .leading, spacing: z(14)) {
            HStack(alignment: .top, spacing: z(14)) {
                Image(systemName: raid.health.symbol)
                    .font(.system(size: z(40)))
                    .foregroundStyle(raid.health.color)
                VStack(alignment: .leading, spacing: z(3)) {
                    Text(raid.name)
                        .font(z.font(20, .semibold))
                        .textSelection(.enabled)
                    Text(L("État : %@", raid.stateLabel))
                        .font(z.font(13, .medium))
                        .foregroundStyle(raid.health.color)
                    Text([L("Volume SoftRAID"), raid.level, Fmt.capacity(raid.total), raid.format, raid.bsdName, raid.mountpoint]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(z.font(12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if !settingsLine.isEmpty {
                        Text(settingsLine)
                            .font(z.font(12))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: z(108)), spacing: z(10))], spacing: z(10)) {
                Tile(title: L("État"), value: raid.stateLabel, fraction: nil, color: raid.health.color, z: z)
                Tile(title: L("Niveau"), value: raid.level, fraction: nil, color: .primary, z: z)
                if raid.free >= 0 {
                    Tile(title: L("Espace libre"), value: Fmt.capacity(raid.free),
                         fraction: raid.total > 0 ? Double(raid.free) / Double(raid.total) : nil, color: .primary, z: z)
                }
                Tile(title: L("Erreurs E/S"), value: Fmt.number(raid.ioErrors), fraction: nil,
                     color: raid.ioErrors > 0 ? .orange : .primary, z: z)
                if let n = raid.totalIOs {
                    Tile(title: L("Entrées/sorties"), value: Fmt.compact(n), fraction: nil, color: .primary, z: z)
                }
                if raid.detailed {
                    Tile(title: L("Validation"), value: raid.neverValidated ? L("Jamais") : raid.lastValidated,
                         fraction: nil, color: .primary, z: z)
                }
            }

            if !raid.issues.isEmpty {
                VStack(alignment: .leading, spacing: z(4)) {
                    ForEach(raid.issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle.fill")
                            .font(z.font(12))
                            .symbolRenderingMode(.multicolor)
                    }
                }
                .padding(z(10))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: z(8)).fill(raid.health.color.opacity(0.12)))
            }
            if raid.detailed && raid.neverValidated {
                Label(L("Ce volume n'a jamais été validé. Une validation relit tout le volume et vérifie sa redondance ; elle se lance depuis SoftRAID."),
                      systemImage: "info.circle")
                    .font(z.font(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("", selection: $tab) {
                Text(L("Disques (%d)", raid.members.count)).tag("attributes")
                Text(L("Journal (%d)", events.count)).tag("journal")
                if !log.isEmpty { Text(L("Journal SoftRAID")).tag("softraid") }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: z(log.isEmpty ? 300 : 460))
            .controlSize(zoom > 1.25 ? .large : .regular)

            if tab == "journal" {
                JournalList(events: events, z: z)
            } else if tab == "softraid" && !log.isEmpty {
                softraidLog
            } else {
                members
            }
        }
        .padding(z(18))
    }

    /// What SoftRAID's tool adds about the volume itself.
    private var settingsLine: String {
        var parts: [String] = []
        if !raid.created.isEmpty { parts.append(L("Créé : %@", raid.created)) }
        if !raid.optimizedFor.isEmpty { parts.append(L("Optimisé pour : %@", raid.optimizedFor)) }
        if !raid.safeguard.isEmpty {
            parts.append(raid.safeguard.lowercased() == "enabled" ? L("Protection contre l'effacement activée") : L("Protection contre l'effacement désactivée"))
        }
        return parts.joined(separator: " · ")
    }

    private var softraidLog: some View {
        Rows(items: log, z: z) { line in
            HStack(alignment: .firstTextBaseline, spacing: z(10)) {
                Image(systemName: line.alarming ? "exclamationmark.triangle.fill" : "circle.fill")
                    .foregroundStyle(line.alarming ? Color.orange : Color.secondary.opacity(0.4))
                    .font(.system(size: z(line.alarming ? 12 : 6)))
                    .frame(width: z(14))
                VStack(alignment: .leading, spacing: z(1)) {
                    Text(line.text)
                        .font(z.font(12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text([line.date?.formatted(date: .abbreviated, time: .standard) ?? "", line.source]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(z.mono(10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, z(1))
        }
        .clipShape(RoundedRectangle(cornerRadius: z(8)))
        .overlay(RoundedRectangle(cornerRadius: z(8)).stroke(.separator))
    }

    private var members: some View {
        Rows(items: raid.members, z: z) { m in
            let drive = drives.first { $0.bsdName == m.bsdName }
            HStack(spacing: z(10)) {
                Image(systemName: (drive?.health ?? .unknown).symbol)
                    .foregroundStyle((drive?.health ?? .unknown).color)
                    .font(.system(size: z(14)))
                Text(drive?.model ?? m.bsdName).font(z.font(13))
                Text(m.bsdName).font(z.mono(12)).foregroundStyle(.secondary)
                Spacer()
                if let n = m.ios {
                    Text(L("%@ E/S", Fmt.compact(n))).font(z.mono(12)).foregroundStyle(.secondary)
                }
                if let e = m.ioErrors {
                    Text(L("%@ erreurs", Fmt.number(e))).font(z.mono(12))
                        .foregroundStyle(e > 0 ? Color.orange : Color.secondary)
                        .frame(width: z(80), alignment: .trailing)
                }
                if let t = drive?.temperature {
                    Text(Fmt.temperature(t)).font(z.mono(12)).foregroundStyle(.secondary)
                }
                Text((drive?.health ?? .unknown).label)
                    .font(z.font(12))
                    .foregroundStyle((drive?.health ?? .unknown).color)
                    .frame(width: z(110), alignment: .trailing)
            }
            .padding(.vertical, z(2))
            .contentShape(Rectangle())
            .onTapGesture { if let drive { select(drive.id) } }
            .help(L("Afficher ce disque"))
        }
        .clipShape(RoundedRectangle(cornerRadius: z(8)))
        .overlay(RoundedRectangle(cornerRadius: z(8)).stroke(.separator))
    }
}

/// A plain scrolling list with alternating rows. SwiftUI's own `List` asks
/// the window server for a 385 MB surface each time it appears; this does not.
struct Rows<Item, Row: View>: View {
    let items: [Item]
    let z: Z
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    row(item)
                        .padding(.horizontal, z(12))
                        .padding(.vertical, z(4))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(i % 2 == 1 ? Color.primary.opacity(0.04) : Color.clear)
                }
            }
            .padding(.vertical, z(4))
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

struct JournalList: View {
    let events: [JournalEvent]
    let z: Z

    var body: some View {
        Group {
            if events.isEmpty {
                Text(L("Aucun événement."))
                    .font(z.font(13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Rows(items: events, z: z) { e in
                    HStack(spacing: z(10)) {
                        Image(systemName: e.severity.symbol)
                            .foregroundStyle(e.severity.color)
                            .font(.system(size: z(13)))
                        Text(e.text).font(z.font(13))
                        Spacer()
                        Text(e.date.formatted(date: .abbreviated, time: .shortened))
                            .font(z.mono(12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, z(2))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: z(8)))
        .overlay(RoundedRectangle(cornerRadius: z(8)).stroke(.separator))
    }
}
