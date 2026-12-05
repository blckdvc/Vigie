import Foundation
import SwiftUI

/// A mounted volume and the physical drives it lives on: one drive most of
/// the time, several for a RAID volume or an APFS container spread over
/// several drives (Fusion Drive).
struct LogicalVolume: Identifiable {
    var id: String { bsdName }
    let bsdName: String
    let name: String
    /// Format, with the RAID level in front for a RAID volume.
    let kind: String
    let mountpoint: String
    let total: Int64
    let free: Int64?
    /// Identifiers of the drives behind the volume, in the order of the drive list.
    let driveIDs: [String]
    /// Sidebar key of the RAID volume this volume belongs to.
    let raidKey: String?
    let health: Health

    var isStartup: Bool { mountpoint == "/" }

    var symbol: String {
        if raidKey != nil { return "square.stack.3d.up.fill" }
        if isStartup { return "macwindow" }
        return "cylinder.split.1x2.fill"
    }

    /// Pairs each mounted volume with the drives and RAID volumes whose
    /// partitions hold it. `mounts` is the mount table, by BSD name.
    static func build(drives: [Drive], raids: [RaidVolume], mounts: [String: SmartReader.Mount]) -> [LogicalVolume] {
        struct Entry {
            var partition: Partition
            var drives: Set<String> = []
            var raid: RaidVolume?
        }
        var index: [String: Entry] = [:]
        func add(_ p: Partition, drives ids: [String], raid: RaidVolume?) {
            var e = index[p.bsdName] ?? Entry(partition: p)
            e.drives.formUnion(ids)
            if let raid { e.raid = raid }
            index[p.bsdName] = e
        }

        let raidByDisk = Dictionary(raids.map { ($0.bsdName, $0) }, uniquingKeysWith: { a, _ in a })
        let driveByDisk = Dictionary(drives.map { ($0.bsdName, $0.id) }, uniquingKeysWith: { a, _ in a })
        for d in drives {
            for p in d.partitions {
                // A RAID volume listed under each of its members: the volumes
                // it holds stand for it, unless it carries a file system itself.
                if let r = raidByDisk[p.bsdName], !r.partitions.contains(where: { $0.bsdName == p.bsdName }) { continue }
                add(p, drives: [d.id], raid: nil)
            }
        }
        for r in raids {
            let members = r.members.compactMap { driveByDisk[$0.bsdName] }
            for p in r.partitions { add(p, drives: members, raid: r) }
        }

        // The startup volume is mounted from a snapshot (disk3s1s1) of its
        // System volume (disk3s1): the snapshot leads to its volume.
        var mountOf: [String: SmartReader.Mount] = [:]
        for (bsd, m) in mounts {
            var key = bsd
            if index[key] == nil, let r = key.range(of: "s[0-9]+$", options: .regularExpression) {
                key = String(key[..<r.lowerBound])
            }
            if index[key] != nil, mountOf[key] == nil || m.path == "/" { mountOf[key] = m }
        }

        let order = Dictionary(drives.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let healthByID = Dictionary(drives.map { ($0.id, $0.health) }, uniquingKeysWith: { a, _ in a })
        var out: [LogicalVolume] = []
        for (bsd, e) in index {
            guard let m = mountOf[bsd], !e.drives.isEmpty || e.raid != nil else { continue }
            let ids = e.drives.sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
            let states = (ids.compactMap { healthByID[$0] } + [e.raid?.health].compactMap { $0 }).filter { $0 != .unknown }
            let format = m.format.isEmpty ? e.partition.kind : m.format
            out.append(LogicalVolume(
                bsdName: bsd,
                name: m.name.isEmpty ? e.partition.name : m.name,
                kind: e.raid.map { r in [r.level, format].filter { !$0.isEmpty }.joined(separator: " · ") } ?? format,
                mountpoint: m.path,
                total: m.total > 0 ? m.total : e.partition.size,
                free: m.free >= 0 && m.total > 0 ? m.free : nil,
                driveIDs: ids,
                raidKey: e.raid?.key,
                health: states.max() ?? .unknown))
        }
        return out.sorted {
            if $0.isStartup != $1.isStartup { return $0.isStartup }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

/// A logical volume, heading the drives it lives on in the sidebar.
struct VolumeRow: View {
    let volume: LogicalVolume
    let selected: Bool
    let z: Z

    var body: some View {
        HStack(spacing: z(6)) {
            Image(systemName: volume.symbol)
                .font(.system(size: z(17)))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(width: z(28))
            VStack(alignment: .leading, spacing: z(2)) {
                Text(volume.name)
                    .font(z.font(13, .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(z.mono(11))
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: volume.health.symbol)
                .font(.system(size: z(14)))
                .foregroundStyle(selected ? .white : volume.health.color)
                .help(volume.health.label)
        }
        .padding(.leading, z(3))
        .padding(.trailing, z(8))
        .padding(.vertical, z(6))
        .foregroundStyle(selected ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: z(7)).fill(selected ? Color.accentColor : .clear))
        .help(volume.mountpoint)
    }

    private var subtitle: String {
        var parts = [volume.kind, Fmt.capacity(volume.total)]
        if let free = volume.free { parts.append(L("%@ libres", Fmt.capacity(free))) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A physical drive shown under a volume it holds.
struct VolumeDriveRow: View {
    let drive: Drive
    let selected: Bool
    let z: Z

    var body: some View {
        HStack(spacing: z(7)) {
            Image(systemName: drive.symbol)
                .font(.system(size: z(13)))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(width: z(18))
            VStack(alignment: .leading, spacing: z(1)) {
                Text(drive.model)
                    .font(z.font(12, .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([drive.bsdName, drive.typeLabel, Fmt.capacity(drive.capacity)].joined(separator: " · "))
                    .font(z.mono(10))
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: drive.health.symbol)
                .font(.system(size: z(12)))
                .foregroundStyle(selected ? .white : drive.health.color)
                .help(drive.health.label)
        }
        .padding(.leading, z(6))
        .padding(.trailing, z(8))
        .padding(.vertical, z(4))
        .foregroundStyle(selected ? .white : .primary)
        .background(RoundedRectangle(cornerRadius: z(6)).fill(selected ? Color.accentColor : .clear))
        .padding(.leading, z(30))
    }
}
