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

    /// Mounted volumes, by BSD name of the device they are mounted from.
    private static func mountedVolumes() -> [String: String] {
        var out: [String: String] = [:]
        var buf: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&buf, MNT_NOWAIT)
        guard n > 0, let buf else { return out }
        for i in 0..<Int(n) {
            var fs = buf[i]
            let from = withUnsafePointer(to: &fs.f_mntfromname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let on = withUnsafePointer(to: &fs.f_mntonname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            guard from.hasPrefix("/dev/") else { continue }
            if fs.f_flags & UInt32(MNT_DONTBROWSE) != 0 && on != "/" { continue }
            let url = URL(fileURLWithPath: on)
            let name = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
            out[String(from.dropFirst(5))] = name
        }
        return out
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
}
