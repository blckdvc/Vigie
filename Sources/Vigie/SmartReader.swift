import Foundation
import IOKit
import CSMART

/// Finds the physical disks in the I/O Registry and reads their SMART data
/// through IOKit's own user clients: no helper tool, no kernel extension, no root.
enum SmartReader {
    private struct Candidate {
        var bsd: String
        var size: Int64
        var service: io_service_t = 0
        var kind: DriveKind = .none
        var device: [String: Any] = [:]
        var proto: [String: Any] = [:]
        var volumes: [String] = []
        var partitions: [Partition] = []
    }

    static func readAll() -> [Drive] {
        let mounted = mountedVolumes()
        var candidates: [Candidate] = []

        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }

        while case let media = IOIteratorNext(it), media != 0 {
            defer { IOObjectRelease(media) }
            guard (prop(media, "Whole") as? Bool) == true,
                  let bsd = prop(media, "BSD Name") as? String,
                  let size = (prop(media, "Size") as? NSNumber)?.int64Value, size > 0
            else { continue }

            var c = Candidate(bsd: bsd, size: size)
            var physical = true
            var chain: [io_registry_entry_t] = []
            var node = media

            // Walk up towards the device. A whole disk that sits on another
            // IOMedia (APFS container, RAID volume) or on a disk image is virtual.
            for _ in 0..<8 {
                var parent: io_registry_entry_t = 0
                guard IORegistryEntryGetParentEntry(node, "IOService", &parent) == KERN_SUCCESS, parent != 0 else { break }
                chain.append(parent)
                node = parent
                let cls = (IOObjectCopyClass(parent)?.takeRetainedValue() as String?) ?? ""
                if IOObjectConformsTo(parent, "IOMedia") != 0 || cls.contains("DiskImage") || cls.contains("HDIX") {
                    physical = false
                    break
                }
                if c.device.isEmpty, let d = prop(parent, "Device Characteristics") as? [String: Any] { c.device = d }
                if c.proto.isEmpty, let p = prop(parent, "Protocol Characteristics") as? [String: Any] { c.proto = p }
                if c.service == 0 {
                    if (prop(parent, "NVMe SMART Capable") as? Bool) == true {
                        c.kind = .nvme; c.service = parent; IOObjectRetain(parent)
                    } else if (prop(parent, "SMART Capable") as? Bool) == true {
                        c.kind = .ata; c.service = parent; IOObjectRetain(parent)
                    }
                }
            }
            chain.forEach { IOObjectRelease($0) }

            let interconnect = (c.proto["Physical Interconnect"] as? String) ?? ""
            if !physical || interconnect == "Virtual Interface" || c.device.isEmpty && c.service == 0 {
                if c.service != 0 { IOObjectRelease(c.service) }
                continue
            }
            c.volumes = volumes(under: media, mounted: mounted)
            var tail: [Partition] = []
            partitions(under: media, level: 1, depth: 0, mounted: mounted, into: &c.partitions, tail: &tail)
            c.partitions += tail
            candidates.append(c)
        }

        // One read per disk, in parallel: a slow disk does not hold the others.
        var drives = [Drive?](repeating: nil, count: candidates.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            let d = read(candidates[i])
            lock.lock(); drives[i] = d; lock.unlock()
        }
        candidates.forEach { if $0.service != 0 { IOObjectRelease($0.service) } }

        return drives.compactMap { $0 }.sorted { diskNumber($0.bsdName) < diskNumber($1.bsdName) }
    }

    private static func read(_ c: Candidate) -> Drive {
        func clean(_ key: String) -> String {
            ((c.device[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var d = Drive(id: c.bsd)
        d.bsdName = c.bsd
        d.capacity = c.size
        d.kind = c.kind
        d.model = clean("Product Name")
        let vendor = clean("Vendor Name")
        if !vendor.isEmpty && !d.model.lowercased().hasPrefix(vendor.lowercased()) { d.model = vendor + " " + d.model }
        d.serial = clean("Serial Number")
        d.firmware = clean("Product Revision Level")
        d.interconnect = (c.proto["Physical Interconnect"] as? String) ?? ""
        d.external = (c.proto["Physical Interconnect Location"] as? String) == "External"
        d.solidState = (c.device["Medium Type"] as? String) != "Rotational"
        d.rpm = (c.device["Rotation Rate"] as? NSNumber)?.intValue
        d.volumes = c.volumes
        d.partitions = c.partitions

        switch c.kind {
        case .nvme:
            var log = [UInt8](repeating: 0, count: 512)
            var ident = [UInt8](repeating: 0, count: 4096)
            var haveIdent: Int32 = 0
            let kr = vg_nvme_read(c.service, &log, &ident, &haveIdent)
            if kr != 0 {
                d.readError = String(format: "IOKit 0x%08X", UInt32(bitPattern: kr))
            } else {
                if haveIdent != 0 {
                    if d.serial.isEmpty { d.serial = ascii(ident[4..<24]) }
                    if d.model.isEmpty { d.model = ascii(ident[24..<64]) }
                    if d.firmware.isEmpty { d.firmware = ascii(ident[64..<72]) }
                }
                HealthRules.apply(nvme: parseNVMe(log), to: &d)
            }
        case .ata:
            var data = [UInt8](repeating: 0, count: 512)
            var thr = [UInt8](repeating: 0, count: 512)
            var ident = [UInt8](repeating: 0, count: 512)
            var exceeded: Int32 = 0, haveThr: Int32 = 0, haveIdent: Int32 = 0, haveStatus: Int32 = 0
            let kr = vg_ata_read(c.service, &data, &thr, &ident, &exceeded, &haveThr, &haveIdent, &haveStatus)
            if kr != 0 {
                d.readError = String(format: "IOKit 0x%08X", UInt32(bitPattern: kr))
            } else {
                if haveIdent != 0 {
                    if d.serial.isEmpty { d.serial = ataString(ident, words: 10..<20) }
                    if d.firmware.isEmpty { d.firmware = ataString(ident, words: 23..<27) }
                    if d.model.isEmpty { d.model = ataString(ident, words: 27..<47) }
                    // Word 217: 1 means "non-rotating media".
                    let rate = Int(ident[434]) | Int(ident[435]) << 8
                    if rate == 1 { d.solidState = true } else if rate > 1 && rate < 0xFFFF { d.solidState = false; d.rpm = d.rpm ?? rate }
                }
                HealthRules.apply(ata: parseATA(data, thresholds: haveThr != 0 ? thr : nil),
                                  verdictFailing: haveStatus != 0 ? exceeded != 0 : nil, to: &d)
            }
        case .none:
            break
        }

        if d.model.isEmpty { d.model = L("Disque %@", c.bsd) }
        if !d.serial.isEmpty { d.id = d.serial }
        return d
    }

    // MARK: Parsing

    static func parseNVMe(_ b: [UInt8]) -> NVMeLog {
        func u64(_ o: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) } }
        func u32(_ o: Int) -> UInt64 { (0..<4).reduce(UInt64(0)) { $0 | UInt64(b[o + $1]) << (8 * UInt64($1)) } }
        var l = NVMeLog()
        l.critical = Int(b[0])
        l.temperature = (Int(b[1]) | Int(b[2]) << 8) - 273
        l.spare = Int(b[3])
        l.spareThreshold = Int(b[4])
        l.used = Int(b[5])
        l.unitsRead = u64(32)
        l.unitsWritten = u64(48)
        l.hostReads = u64(64)
        l.hostWrites = u64(80)
        l.busyMinutes = u64(96)
        l.powerCycles = u64(112)
        l.powerOnHours = u64(128)
        l.unsafeShutdowns = u64(144)
        l.mediaErrors = u64(160)
        l.errorEntries = u64(176)
        l.warningTempMinutes = u32(192)
        l.criticalTempMinutes = u32(196)
        return l
    }

    static func parseATA(_ data: [UInt8], thresholds: [UInt8]?) -> [RawATA] {
        var limits: [Int: Int] = [:]
        if let t = thresholds {
            for i in 0..<30 {
                let o = 2 + i * 12
                if t[o] != 0 { limits[Int(t[o])] = Int(t[o + 1]) }
            }
        }
        var out: [RawATA] = []
        for i in 0..<30 {
            let o = 2 + i * 12
            let id = Int(data[o])
            guard id != 0 else { continue }
            let raw = (0..<6).reduce(UInt64(0)) { $0 | UInt64(data[o + 5 + $1]) << (8 * UInt64($1)) }
            out.append(RawATA(id: id, flags: Int(data[o + 1]) | Int(data[o + 2]) << 8, value: Int(data[o + 3]),
                              worst: Int(data[o + 4]), threshold: limits[id] ?? 0, raw: raw))
        }
        return out
    }

    private static func ascii(_ bytes: ArraySlice<UInt8>) -> String {
        String(bytes: bytes.filter { $0 >= 32 && $0 < 127 }, encoding: .ascii)?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// ATA strings store each pair of characters swapped.
    private static func ataString(_ b: [UInt8], words: Range<Int>) -> String {
        var out: [UInt8] = []
        for w in words { out.append(b[w * 2 + 1]); out.append(b[w * 2]) }
        return ascii(out[...])
    }

    // MARK: Registry helpers

    private static func prop(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func diskNumber(_ bsd: String) -> Int {
        Int(bsd.drop { !$0.isNumber }.prefix { $0.isNumber }) ?? Int.max
    }

    struct Mount {
        let name: String
        let path: String
        let free: Int64
        let format: String
    }

    /// The mount table, by BSD name of the device each volume is mounted from.
    /// Reads into its own buffer: `getmntinfo` shares one between threads, and
    /// drives and RAID volumes are read at the same time.
    private static func mountTable() -> [String: Mount] {
        var out: [String: Mount] = [:]
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return out }
        let capacity = Int(count) + 8
        let table = UnsafeMutablePointer<statfs>.allocate(capacity: capacity)
        defer { table.deallocate() }
        let n = getfsstat(table, Int32(capacity * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard n > 0 else { return out }
        func text<T>(_ field: inout T, _ length: Int) -> String {
            withUnsafePointer(to: &field) { $0.withMemoryRebound(to: CChar.self, capacity: length) { String(cString: $0) } }
        }
        for i in 0..<Int(n) {
            var fs = table[i]
            let from = text(&fs.f_mntfromname, Int(MAXPATHLEN))
            let on = text(&fs.f_mntonname, Int(MAXPATHLEN))
            guard from.hasPrefix("/dev/") else { continue }
            if fs.f_flags & UInt32(MNT_DONTBROWSE) != 0 && on != "/" { continue }
            let url = URL(fileURLWithPath: on)
            let name = (try? url.resourceValues(forKeys: [URLResourceKey.volumeNameKey]).volumeName) ?? url.lastPathComponent
            let type = text(&fs.f_fstypename, Int(MFSTYPENAMELEN))
            let format = ["hfs": "HFS+", "apfs": "APFS", "exfat": "exFAT", "msdos": "FAT"][type] ?? type.uppercased()
            out[String(from.dropFirst(5))] = Mount(name: name, path: on, free: Int64(fs.f_bavail) * Int64(fs.f_bsize), format: format)
        }
        return out
    }

    /// Where each mounted device is mounted, by BSD name.
    static func mountPaths() -> [String: String] { mountTable().mapValues(\.path) }

    /// Names of the mounted volumes, by BSD name of their device.
    private static func mountedVolumes() -> [String: String] {
        mountTable().mapValues(\.name)
    }

    /// Names of the mounted volumes found anywhere below a physical disk.
    private static func volumes(under media: io_registry_entry_t, mounted: [String: String]) -> [String] {
        var names: [String] = []
        var it: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(media, "IOService", IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        while case let child = IOIteratorNext(it), child != 0 {
            if let bsd = prop(child, "BSD Name") as? String, let name = mounted[bsd], !names.contains(name) {
                names.append(name)
            }
            IOObjectRelease(child)
        }
        return names
    }

    // MARK: RAID volumes

    /// SoftRAID volumes, as the driver that ships with macOS publishes them in
    /// the I/O Registry: level, size, member disks and I/O error count. The
    /// state is left empty; the driver does not publish it.
    static func raidVolumes() -> [RaidVolume] {
        let table = mountTable()
        let mounted = table.mapValues(\.name)
        var out: [RaidVolume] = []
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMedia"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        while case let media = IOIteratorNext(it), media != 0 {
            defer { IOObjectRelease(media) }
            guard let number = prop(media, "SoftRAID Volume ID") as? NSNumber,
                  let bsd = prop(media, "BSD Name") as? String else { continue }
            var v = RaidVolume(id: String(format: "%016llX", number.uint64Value))
            v.bsdName = bsd
            v.level = (prop(media, "RAID Level") as? String) ?? ""
            v.total = (prop(media, "Size") as? NSNumber)?.int64Value ?? 0
            let providers = (prop(media, "SoftRAID Provider Array") as? [String]) ?? []
            var disks: [String] = []
            for p in providers {
                // "disk8s3" → "disk8"
                let digits = p.dropFirst(4).prefix { $0.isNumber }
                let disk = String(p.prefix(4)) + digits
                if !disks.contains(disk) { disks.append(disk) }
            }
            v.members = disks.sorted { diskNumber($0) < diskNumber($1) }.map { RaidMember(bsdName: $0, role: "") }

            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(media, "IOService", &parent) == KERN_SUCCESS, parent != 0 {
                if let stats = prop(parent, "Statistics") as? [String: Any] {
                    let r = (stats["Errors (Read)"] as? NSNumber)?.uint64Value ?? 0
                    let w = (stats["Errors (Write)"] as? NSNumber)?.uint64Value ?? 0
                    v.ioErrors = r + w
                }
                IOObjectRelease(parent)
            }

            // What the volume holds: itself when it carries a file system
            // directly, else its partitions and their volumes.
            var tail: [Partition] = []
            partitions(under: media, level: 1, depth: 0, mounted: mounted, into: &v.partitions, tail: &tail)
            v.partitions += tail
            if v.partitions.isEmpty {
                let content = (prop(media, "Content") as? String) ?? ""
                let kind = contentNames[content].map { L($0) } ?? (content.count == 36 || content.isEmpty ? L("Inconnu") : content)
                v.partitions = [Partition(bsdName: bsd, name: mounted[bsd] ?? kind, kind: kind, size: v.total,
                                          mounted: mounted[bsd] != nil, level: 1)]
            }
            if let main = v.partitions.first(where: { $0.mounted }), let m = table[main.bsdName] {
                v.name = main.name; v.mountpoint = m.path; v.free = m.free; v.format = m.format
            } else {
                v.name = v.partitions.first?.name ?? bsd
                v.free = -1
            }
            out.append(v)
        }
        return out.sorted { diskNumber($0.bsdName) < diskNumber($1.bsdName) }
    }

    // MARK: Partitions

    private static let contentNames: [String: String] = [
        "C12A7328-F81F-11D2-BA4B-00A0C93EC93B": "Partition EFI",
        "EFI": "Partition EFI",
        "7C3457EF-0000-11AA-AA11-00306543ECAC": "Conteneur APFS",
        "Apple_APFS": "Conteneur APFS",
        "69646961-6700-11AA-AA11-00306543ECAC": "Démarrage du système (APFS)",
        "Apple_APFS_ISC": "Démarrage du système (APFS)",
        "52637672-7900-11AA-AA11-00306543ECAC": "Récupération (APFS)",
        "Apple_APFS_Recovery": "Récupération (APFS)",
        "41504653-0000-11AA-AA11-00306543ECAC": "Volume APFS",
        "48465300-0000-11AA-AA11-00306543ECAC": "HFS+",
        "Apple_HFS": "HFS+",
        "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7": "Données Windows (exFAT, NTFS, FAT)",
        "0FC63DAF-8483-4772-8E79-3D69D8477DE4": "Linux",
        "B6FA30DA-92D2-4A9A-96F1-871EC6486200": "SoftRAID",
        "2E313465-19B9-463F-8126-8A7993773801": "SoftRAID",
        "FA709C7E-65B1-4593-BFD5-E71D61DE9B02": "SoftRAID",
    ]

    /// Walks the registry below a drive and lists its partitions, then the
    /// volumes inside them. Volumes built across several drives (RAID) go to `tail`.
    private static func partitions(under entry: io_registry_entry_t, level: Int, depth: Int, mounted: [String: String],
                                   into out: inout [Partition], tail: inout [Partition]) {
        guard depth < 12 else { return }
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, "IOService", &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let child = IOIteratorNext(it), child != 0 {
            defer { IOObjectRelease(child) }
            var next = level
            if IOObjectConformsTo(child, "IOMedia") != 0, let bsd = prop(child, "BSD Name") as? String {
                let cls = (IOObjectCopyClass(child)?.takeRetainedValue() as String?) ?? ""
                if cls.contains("Snapshot") { continue }
                let whole = (prop(child, "Whole") as? Bool) == true
                // An APFS container's synthesized disk adds nothing: go straight to its volumes.
                let transparent = whole && cls == "AppleAPFSMedia"
                if !transparent && !out.contains(where: { $0.bsdName == bsd }) && !tail.contains(where: { $0.bsdName == bsd }) {
                    let content = (prop(child, "Content") as? String) ?? ""
                    var kind = contentNames[content].map { L($0) } ?? (content.count == 36 ? L("Inconnu") : content)
                    if cls == "AppleAPFSVolume" {
                        kind = "APFS"
                        if let role = (prop(child, "Role") as? [String])?.first, role != "None" { kind += " · " + role }
                    }
                    var buf = [CChar](repeating: 0, count: 128)
                    IORegistryEntryGetName(child, &buf)
                    var name = String(cString: buf)
                    if name.hasPrefix("Untitled") || name.isEmpty { name = kind }
                    let size = (prop(child, "Size") as? NSNumber)?.int64Value ?? 0
                    let p = Partition(bsdName: bsd, name: mounted[bsd] ?? name, kind: kind, size: size,
                                      mounted: mounted[bsd] != nil, level: whole ? 1 : level)
                    if whole {
                        tail.append(Partition(bsdName: bsd, name: p.name, kind: L("Volume RAID · %@", kind), size: size,
                                              mounted: p.mounted, level: 1))
                    } else {
                        out.append(p)
                    }
                    next = level + 1
                }
            }
            partitions(under: child, level: next, depth: depth + 1, mounted: mounted, into: &out, tail: &tail)
        }
    }
}
