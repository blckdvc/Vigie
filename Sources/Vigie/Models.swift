import Foundation
import SwiftUI

/// Localized text: the keys are the French strings of the code.
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Locale.current, arguments: args)
}

enum Health: Int, Codable, Comparable {
    case good = 0, warning = 1, failing = 2, unknown = -1

    static func < (a: Health, b: Health) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .good: return L("Bon")
        case .warning: return L("À surveiller")
        case .failing: return L("Défaillant")
        case .unknown: return L("Inconnu")
        }
    }

    var color: Color {
        switch self {
        case .good: return .green
        case .warning: return .orange
        case .failing: return .red
        case .unknown: return .gray
        }
    }

    var nsColor: NSColor {
        switch self {
        case .good: return .systemGreen
        case .warning: return .systemOrange
        case .failing: return .systemRed
        case .unknown: return .systemGray
        }
    }

    var symbol: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failing: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }
}

enum DriveKind: String { case nvme, ata, none }

/// One line of the attribute table.
struct SmartAttribute: Identifiable, Hashable {
    let id: Int
    let name: String
    let value: Int?
    let worst: Int?
    let threshold: Int?
    let raw: UInt64
    let rawText: String
    let status: Health
}

/// A partition or a volume found on a drive, for the tree of the sidebar.
struct Partition: Hashable {
    let bsdName: String
    let name: String
    let kind: String
    let size: Int64
    let mounted: Bool
    /// 1 for a partition of the drive, 2 for a volume inside a partition.
    let level: Int
}

struct Drive: Identifiable {
    var id: String
    var bsdName = ""
    var model = ""
    var serial = ""
    var firmware = ""
    var capacity: Int64 = 0
    var kind: DriveKind = .none
    var interconnect = ""
    var external = false
    var solidState = true
    var rpm: Int?
    var volumes: [String] = []
    var partitions: [Partition] = []

    var temperature: Int?
    var powerOnHours: UInt64?
    var powerCycles: UInt64?
    var bytesWritten: UInt64?
    var bytesRead: UInt64?
    /// Remaining life of an SSD, in percent.
    var lifeLeft: Int?

    var health: Health = .unknown
    var score: Int?
    var issues: [String] = []
    var attributes: [SmartAttribute] = []
    /// Counters followed from one reading to the next (key → value).
    var counters: [String: UInt64] = [:]
    var readError: String?

    var interfaceLabel: String {
        let base: String
        switch kind {
        case .nvme: base = "NVMe"
        case .ata: base = "SATA"
        case .none: base = interconnect.isEmpty ? L("Inconnu") : interconnect
        }
        return base + " · " + (external ? L("externe") : L("interne"))
    }

    var typeLabel: String {
        if !solidState {
            if let rpm, rpm > 1 { return L("Disque dur · %d tr/min", rpm) }
            return L("Disque dur")
        }
        return "SSD"
    }

    var symbol: String {
        if external { return "externaldrive.fill" }
        return "internaldrive.fill"
    }
}

enum Fmt {
    static func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(n, UInt64(Int64.max))), countStyle: .file)
    }

    static func capacity(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    static func number(_ n: UInt64) -> String { n.formatted(.number) }

    /// A large count in short form: 26.8 M.
    static func compact(_ n: UInt64) -> String { n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }

    static func hours(_ h: UInt64) -> String {
        if h < 48 { return L("%@ h", number(h)) }
        let days = Double(h) / 24
        if days < 365 { return L("%@ h (%d j)", number(h), Int(days)) }
        return L("%@ h (%@ ans)", number(h), (days / 365.25).formatted(.number.precision(.fractionLength(1))))
    }

    /// Power-on time in its most telling unit.
    static func duration(_ h: UInt64) -> String {
        if h < 48 { return L("%@ h", number(h)) }
        let days = Double(h) / 24
        if days < 365 { return L("%d jours", Int(days)) }
        return L("%@ ans", (days / 365.25).formatted(.number.precision(.fractionLength(1))))
    }

    static func temperature(_ c: Int) -> String { "\(c) °C" }
}

struct Z {
    let k: Double
    func callAsFunction(_ v: CGFloat) -> CGFloat { v * k }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * k, weight: weight) }
    func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size * k, weight: weight).monospacedDigit()
    }
}

enum Prefs {
    static var demo: Bool { UserDefaults.standard.bool(forKey: "demoData") }
    /// A switch of the settings. `bool(forKey:)` also understands a launch
    /// argument such as `-useSoftRAID NO`, which arrives as text.
    static func flag(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? value : UserDefaults.standard.bool(forKey: key)
    }
    static var demoStage: String { UserDefaults.standard.string(forKey: "demoStage") ?? "" }
}
