import AppKit
import Foundation
import Sparkle
import UserNotifications

struct JournalEvent: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var driveID: String
    var model: String
    var text: String
    var severity: Health
}

private struct Baseline: Codable {
    var health: Health
    var counters: [String: UInt64]
    /// RAID volumes only: the state last seen.
    var state: String?
}

private struct JournalFile: Codable {
    var baselines: [String: Baseline] = [:]
    var events: [JournalEvent] = []
}

@MainActor
final class Store: ObservableObject {
    static let shared = Store()

    @Published var drives: [Drive] = []
    @Published var raids: [RaidVolume] = []
    /// SoftRAID's own log, when the option to consult SoftRAID is on.
    @Published var raidLog: [RaidLogLine] = []
    @Published var events: [JournalEvent] = []
    @Published var lastRefresh: Date?
    @Published var refreshing = false
    /// How long the last reading of all the drives took, in seconds.
    @Published var lastDuration: Double?
    @Published var journalBytes: Int64 = 0

    /// False when the last reading was a background one, without SoftRAID's details.
    private(set) var lastFull = true
    /// The mount table of the last reading, by BSD name of the device.
    private(set) var mounts: [String: SmartReader.Mount] = [:]
    private var baselines: [String: Baseline] = [:]
    private var timer: Timer?
    private var pending: DispatchWorkItem?

    private static let journalURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Vigie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("journal.json")
    }()

    /// Every mounted volume with the physical drives it lives on.
    var volumes: [LogicalVolume] {
        LogicalVolume.build(drives: drives, raids: raids, mounts: Prefs.demo ? DemoData.mounts : mounts)
    }

    /// Worst state among the disks and RAID volumes that report one.
    var worst: Health {
        (drives.map(\.health) + raids.map(\.health)).filter { $0 != .unknown }.max() ?? .unknown
    }

    private init() {
        if Prefs.demo {
            drives = Prefs.demoStage == "empty" ? [] : DemoData.drives
            raids = Prefs.demoStage == "empty" ? [] : DemoData.raids
            raidLog = Prefs.demoStage == "empty" ? [] : DemoData.raidLog
            events = Prefs.demoStage == "empty" ? [] : DemoData.events
            journalBytes = Prefs.demoStage == "empty" ? 0 : 1_640
            lastRefresh = Date()
            return
        }
        loadJournal()
        refresh()
        schedule()
        // A disk plugged in or removed: read again, once things have settled.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didWakeNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshSoon() }
            }
        }
        if Prefs.flag("notify", default: true) {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    // MARK: Reading

    func refresh() {
        guard !Prefs.demo, !refreshing else { return }
        refreshing = true
        // Nobody looks at the details while the window is closed.
        let full = NSApp.windows.contains { $0.isVisible && $0.frameAutosaveName == "VigieMain" }
        Task.detached(priority: .utility) {
            let start = Date()
            // The RAID tool is a separate process: let it run while the drives are read.
            let raidTask = Task.detached(priority: .utility) { RaidReader.readAll(full: full) }
            let read = SmartReader.readAll()
            let (volumes, log) = await raidTask.value
            let table = SmartReader.mountTable()
            let elapsed = Date().timeIntervalSince(start)
            await MainActor.run {
                self.lastDuration = elapsed
                self.drives = read
                let resolved = self.resolve(volumes)
                self.raids = resolved
                if full { self.raidLog = log }
                self.lastFull = full
                self.lastRefresh = Date()
                self.refreshing = false
                self.mounts = table
                self.updateKeepAwake()
                self.compare(read, resolved)
            }
        }
    }

    private func refreshSoon() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    /// What can be kept from sleeping: each RAID volume as a whole (a read
    /// on it reaches all its member disks), then each drive that is not part
    /// of one and holds a mounted volume other than the startup one.
    struct KeepAwakeChoice: Identifiable {
        let id: String
        let title: String
        let detail: String
        let targets: [KeepAwake.Target]
    }

    var keepAwakeChoices: [KeepAwakeChoice] {
        func path(_ bsd: String) -> String? { Prefs.demo ? "/Volumes/" + bsd : mounts[bsd]?.path }
        var out: [KeepAwakeChoice] = []
        var memberDisks: Set<String> = []
        for r in raids {
            memberDisks.formUnion(r.members.map(\.bsdName))
            let targets = r.partitions.filter(\.mounted).compactMap { path($0.bsdName) }.filter { $0 != "/" }
                .map { KeepAwake.Target(path: $0, wide: true) }
            guard !targets.isEmpty else { continue }
            out.append(KeepAwakeChoice(id: r.key, title: r.name,
                                       detail: [r.level, L("%d disques", r.members.count), Fmt.capacity(r.total)].joined(separator: " · "),
                                       targets: targets))
        }
        for d in drives where !memberDisks.contains(d.bsdName) && !(Prefs.demo && !d.external) {
            let volumes = d.partitions.filter(\.mounted)
            let targets = volumes.compactMap { path($0.bsdName) }.filter { $0 != "/" }
                .map { KeepAwake.Target(path: $0, wide: false) }
            guard !targets.isEmpty else { continue }
            out.append(KeepAwakeChoice(id: d.id, title: d.model,
                                       detail: [d.typeLabel, Fmt.capacity(d.capacity), volumes.map(\.name).joined(separator: ", ")].joined(separator: " · "),
                                       targets: targets))
        }
        return out
    }

    /// The choices ticked in the settings.
    static var keepAwakeChosen: Set<String> {
        Set((UserDefaults.standard.string(forKey: "keepAwakeChosen") ?? "").split(separator: "\n").map(String.init))
    }

    func updateKeepAwake() {
        guard !Prefs.demo else { return }
        let chosen = Self.keepAwakeChosen
        let choices = keepAwakeChoices
        KeepAwake.shared.update(targets: choices.filter { chosen.contains($0.id) }.flatMap(\.targets),
                                all: choices.flatMap(\.targets))
    }

    /// (Re)arms the periodic reading from the interval chosen in the settings.
    func schedule() {
        timer?.invalidate()
        timer = nil
        guard !Prefs.demo else { return }
        let minutes = UserDefaults.standard.object(forKey: "refreshMinutes") as? Int ?? 30
        guard minutes > 0 else { return }
        let t = Timer.scheduledTimer(withTimeInterval: TimeInterval(minutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = TimeInterval(minutes * 6)
        timer = t
    }

    /// Without SoftRAID's tool the driver does not say whether a volume is
    /// degraded: a member disk seen before and now gone tells it.
    private func resolve(_ volumes: [RaidVolume]) -> [RaidVolume] {
        volumes.map { v in
            guard v.state.isEmpty else { return v }
            var v = v
            let known = Int(baselines[v.key]?.counters["members"] ?? 0)
            v.missing = max(0, known - v.members.count)
            v.state = v.missing > 0 ? "degraded" : "normal"
            return v
        }
    }

    // MARK: Journal

    /// Compares a reading with what was last seen of each disk — including
    /// before the app was quit — and records what got worse.
    private func compare(_ read: [Drive], _ volumes: [RaidVolume]) {
        var new: [JournalEvent] = []
        // A member count seen for the first time must reach the disk even without an event.
        var dirty = false
        for r in volumes where r.health != .unknown {
            func add(_ text: String, _ severity: Health) {
                new.append(JournalEvent(date: Date(), driveID: r.key, model: r.name, text: text, severity: severity))
            }
            if let b = baselines[r.key] {
                if let old = b.state, old != r.state {
                    var before = r
                    before.state = old
                    add(L("État : %@ → %@", before.stateLabel, r.stateLabel), r.health)
                }
                if let old = b.counters["io"], r.ioErrors > old {
                    add(L("%@ : %@ → %@", L("Erreurs d'entrée/sortie"), Fmt.number(old), Fmt.number(r.ioErrors)), max(r.health, .warning))
                }
            } else {
                add(L("Volume RAID détecté — état : %@", r.stateLabel), r.health)
            }
            // The tool's word on the state settles how many members there should be.
            let known = r.detailed && r.state == "normal" ? 0 : baselines[r.key]?.counters["members"] ?? 0
            if baselines[r.key]?.counters["members"] != max(known, UInt64(r.members.count)) { dirty = true }
            baselines[r.key] = Baseline(health: r.health,
                                        counters: ["io": r.ioErrors, "members": max(known, UInt64(r.members.count))],
                                        state: r.state)
        }
        for d in read where d.kind != .none && d.readError == nil {
            func add(_ text: String, _ severity: Health) {
                new.append(JournalEvent(date: Date(), driveID: d.id, model: d.model, text: text, severity: severity))
            }
            if let b = baselines[d.id] {
                if b.health != d.health {
                    add(L("État : %@ → %@", b.health.label, d.health.label), d.health)
                }
                for (key, value) in d.counters.sorted(by: { $0.key < $1.key }) {
                    if let old = b.counters[key], value > old {
                        add(L("%@ : %@ → %@", HealthRules.counterName(key), Fmt.number(old), Fmt.number(value)), max(d.health, .warning))
                    }
                }
            } else {
                add(L("Disque détecté — état : %@", d.health.label), d.health)
            }
            baselines[d.id] = Baseline(health: d.health, counters: d.counters)
        }
        guard !new.isEmpty else {
            if dirty { saveJournal() }
            return
        }
        events.insert(contentsOf: new.reversed(), at: 0)
        saveJournal()
        if Prefs.flag("notify", default: true) {
            for e in new where e.severity >= .warning { notify(e) }
        }
        Mailer.send(alerts: new.filter { $0.severity >= .warning })
    }

    private func notify(_ e: JournalEvent) {
        let content = UNMutableNotificationContent()
        content.title = e.model
        content.body = e.text
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: e.id.uuidString, content: content, trigger: nil))
    }

    /// A notification that says nothing is wrong, to check they come through.
    func testNotification() {
        guard !Prefs.demo else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            let content = UNMutableNotificationContent()
            content.title = "Vigie"
            content.body = L("Ceci est un essai : les notifications de Vigie arrivent bien.")
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    private func loadJournal() {
        guard let data = try? Data(contentsOf: Self.journalURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(JournalFile.self, from: data) else { return }
        baselines = file.baselines
        events = file.events
        journalBytes = Int64(data.count)
    }

    private func saveJournal() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(JournalFile(baselines: baselines, events: events)) else { return }
        try? data.write(to: Self.journalURL, options: .atomic)
        journalBytes = Int64(data.count)
    }

    func clearJournal() {
        guard !Prefs.demo else { return }
        events = []
        saveJournal()
    }

    // MARK: Report

    func report(for d: Drive) -> String {
        var lines: [String] = []
        lines.append("\(d.model) — \(d.health.label)" + (d.score.map { " (\($0) %)" } ?? ""))
        lines.append(L("%@ : %@", L("Numéro de série"), d.serial))
        lines.append(L("%@ : %@", L("Micrologiciel"), d.firmware))
        lines.append(L("%@ : %@", L("Capacité"), Fmt.capacity(d.capacity)))
        lines.append(L("%@ : %@", L("Interface"), "\(d.interfaceLabel) · \(d.typeLabel) · \(d.bsdName)"))
        if let t = d.temperature { lines.append(L("%@ : %@", L("Température"), Fmt.temperature(t))) }
        if let h = d.powerOnHours { lines.append(L("%@ : %@", L("Heures de fonctionnement"), Fmt.hours(h))) }
        if !d.issues.isEmpty {
            lines.append("")
            lines.append(contentsOf: d.issues.map { "⚠︎ " + $0 })
        }
        lines.append("")
        for a in d.attributes {
            if d.kind == .ata {
                let cols = [String(a.id), a.name, "\(a.value ?? 0)", "\(a.worst ?? 0)", "\(a.threshold ?? 0)", a.rawText, a.status.label]
                lines.append(cols.joined(separator: "\t"))
            } else {
                lines.append("\(a.name)\t\(a.rawText)\t\(a.status.label)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Sparkle, started only outside the demonstration mode.
@MainActor
final class Updater {
    static let shared = Updater()
    private let controller: SPUStandardUpdaterController?

    private init() {
        controller = Prefs.demo ? nil
            : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    func check() { controller?.checkForUpdates(nil) }
}
