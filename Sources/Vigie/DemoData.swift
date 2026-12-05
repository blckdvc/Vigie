import Foundation

/// Invented disks for the demonstration mode (`-demoData YES`): nothing here
/// is read from the machine, and nothing is written to it.
enum DemoData {
    static var drives: [Drive] {
        var out: [Drive] = []

        var a = Drive(id: "demo1")
        a.bsdName = "disk0"; a.model = "Wrenfield NV2 Pro 2TB"; a.serial = "WF2P-0000-DEMO-01"; a.firmware = "3.1.0"
        a.capacity = 2_000_398_934_016; a.kind = .nvme; a.interconnect = "PCI-Express"; a.volumes = ["Macintosh HD"]
        var la = NVMeLog()
        la.temperature = 34; la.used = 3; la.unitsRead = 61_204_118; la.unitsWritten = 38_770_412
        la.hostReads = 912_440_118; la.hostWrites = 604_118_220; la.busyMinutes = 1_904
        la.powerCycles = 412; la.powerOnHours = 6_120; la.unsafeShutdowns = 9
        HealthRules.apply(nvme: la, to: &a)
        a.partitions = [
            Partition(bsdName: "disk0s1", name: L("Démarrage du système (APFS)"), kind: L("Démarrage du système (APFS)"), size: 524_288_000, mounted: false, level: 1),
            Partition(bsdName: "disk0s2", name: L("Conteneur APFS"), kind: L("Conteneur APFS"), size: 1_994_505_000_000, mounted: false, level: 1),
            Partition(bsdName: "disk3s1", name: "Macintosh HD", kind: "APFS · System", size: 1_994_505_000_000, mounted: true, level: 2),
            Partition(bsdName: "disk3s5", name: "Data", kind: "APFS · Data", size: 1_994_505_000_000, mounted: true, level: 2),
            Partition(bsdName: "disk0s3", name: L("Récupération (APFS)"), kind: L("Récupération (APFS)"), size: 5_368_664_064, mounted: false, level: 1),
        ]
        out.append(a)

        var b = Drive(id: "demo2")
        b.bsdName = "disk4"; b.model = "Larkspur IronVault 8TB"; b.serial = "LK8V-0000-DEMO-02"; b.firmware = "LV04"
        b.capacity = 8_001_563_222_016; b.kind = .ata; b.interconnect = "SATA"; b.external = true
        b.solidState = false; b.rpm = 7200; b.volumes = ["Archive"]
        HealthRules.apply(ata: hdd(hours: 18_204, realloc: 0, pending: 0, temp: 36), verdictFailing: false, to: &b)
        b.partitions = [
            Partition(bsdName: "disk4s1", name: L("Partition EFI"), kind: L("Partition EFI"), size: 209_715_200, mounted: false, level: 1),
            Partition(bsdName: "disk4s2", name: "SoftRAID", kind: "SoftRAID", size: 8_001_353_506_816, mounted: false, level: 1),
            Partition(bsdName: "disk9", name: "Archive", kind: L("Volume RAID · %@", "APFS"), size: 8_001_353_506_816, mounted: true, level: 1),
        ]
        out.append(b)

        var c = Drive(id: "demo3")
        c.bsdName = "disk5"; c.model = "Larkspur IronVault 8TB"; c.serial = "LK8V-0000-DEMO-03"; c.firmware = "LV04"
        c.capacity = 8_001_563_222_016; c.kind = .ata; c.interconnect = "SATA"; c.external = true
        c.solidState = false; c.rpm = 7200; c.volumes = ["Archive"]
        HealthRules.apply(ata: hdd(hours: 31_877, realloc: 24, pending: 8, temp: 41), verdictFailing: false, to: &c)
        c.partitions = [
            Partition(bsdName: "disk5s1", name: L("Partition EFI"), kind: L("Partition EFI"), size: 209_715_200, mounted: false, level: 1),
            Partition(bsdName: "disk5s2", name: "SoftRAID", kind: "SoftRAID", size: 8_001_353_506_816, mounted: false, level: 1),
            Partition(bsdName: "disk9", name: "Archive", kind: L("Volume RAID · %@", "APFS"), size: 8_001_353_506_816, mounted: true, level: 1),
        ]
        out.append(c)

        var d = Drive(id: "demo4")
        d.bsdName = "disk6"; d.model = "Bluefinch S500 1TB"; d.serial = "BF5S-0000-DEMO-04"; d.firmware = "B5.20"
        d.capacity = 1_000_204_886_016; d.kind = .ata; d.interconnect = "SATA"; d.external = true
        d.solidState = true; d.volumes = ["Scratch"]
        HealthRules.apply(ata: [
            RawATA(id: 5, flags: 0x33, value: 100, worst: 100, threshold: 10, raw: 0),
            RawATA(id: 9, flags: 0x32, value: 91, worst: 91, threshold: 0, raw: 41_310),
            RawATA(id: 12, flags: 0x32, value: 98, worst: 98, threshold: 0, raw: 1_822),
            RawATA(id: 177, flags: 0x13, value: 4, worst: 4, threshold: 5, raw: 2_961),
            RawATA(id: 179, flags: 0x13, value: 100, worst: 100, threshold: 10, raw: 0),
            RawATA(id: 181, flags: 0x32, value: 100, worst: 100, threshold: 10, raw: 0),
            RawATA(id: 182, flags: 0x32, value: 100, worst: 100, threshold: 10, raw: 0),
            RawATA(id: 187, flags: 0x32, value: 100, worst: 100, threshold: 0, raw: 0),
            RawATA(id: 190, flags: 0x32, value: 62, worst: 48, threshold: 0, raw: 38),
            RawATA(id: 199, flags: 0x3E, value: 100, worst: 100, threshold: 0, raw: 0),
            RawATA(id: 235, flags: 0x12, value: 99, worst: 99, threshold: 0, raw: 211),
            RawATA(id: 241, flags: 0x32, value: 99, worst: 99, threshold: 0, raw: 1_184_220_441_600),
        ], verdictFailing: true, to: &d)
        d.partitions = [
            Partition(bsdName: "disk6s1", name: L("Partition EFI"), kind: L("Partition EFI"), size: 209_715_200, mounted: false, level: 1),
            Partition(bsdName: "disk6s2", name: L("Conteneur APFS"), kind: L("Conteneur APFS"), size: 999_995_170_816, mounted: false, level: 1),
            Partition(bsdName: "disk7s1", name: "Scratch", kind: "APFS", size: 999_995_170_816, mounted: true, level: 2),
        ]
        out.append(d)

        var e = Drive(id: "demo5")
        e.bsdName = "disk8"; e.model = "Wrenfield Pocket 1TB"; e.capacity = 1_000_204_886_016
        e.interconnect = "USB"; e.external = true; e.solidState = true; e.volumes = ["Pocket"]
        e.partitions = [
            Partition(bsdName: "disk8s1", name: "Pocket", kind: L("Données Windows (exFAT, NTFS, FAT)"), size: 1_000_204_886_016, mounted: true, level: 1),
        ]
        out.append(e)

        return out
    }

    /// The mount table of the demonstration, by BSD name.
    static var mounts: [String: SmartReader.Mount] {
        [
            "disk3s1s1": .init(name: "Macintosh HD", path: "/", free: 1_204_388_120_576, format: "APFS", total: 1_994_505_000_000),
            "disk10s1": .init(name: "Archive", path: "/Volumes/Archive", free: 3_204_118_220_800, format: "APFS", total: 8_001_563_222_016),
            "disk10s2": .init(name: "Projects", path: "/Volumes/Projects", free: 3_204_118_220_800, format: "APFS", total: 8_001_563_222_016),
            "disk7s1": .init(name: "Scratch", path: "/Volumes/Scratch", free: 412_880_150_528, format: "APFS", total: 999_995_170_816),
            "disk8s1": .init(name: "Pocket", path: "/Volumes/Pocket", free: 655_100_313_600, format: "exFAT", total: 1_000_204_886_016),
        ]
    }

    /// A mirror made of the two hard drives; `-demoStage degraded` shows it in trouble.
    static var raids: [RaidVolume] {
        var r = RaidVolume(id: "DEMO0000RAID0001")
        r.name = "Archive"; r.bsdName = "disk9"; r.mountpoint = "/Volumes/Archive"; r.level = "RAID 1"
        r.format = "APFS"; r.total = 8_001_563_222_016; r.free = 3_204_118_220_800
        r.created = "Mar 3, 2025"; r.lastValidated = "Nov 12, 2026"
        let degraded = Prefs.demoStage == "degraded"
        r.state = degraded ? "degraded" : "normal"
        r.ioErrors = degraded ? 3 : 0
        r.members = [RaidMember(bsdName: "disk4", role: "primary disk", ios: 41_204_118, ioErrors: 0),
                     RaidMember(bsdName: "disk5", role: "secondary disk", ios: 41_198_402, ioErrors: degraded ? 3 : 0)]
        r.totalIOs = 82_402_520; r.optimizedFor = "Workstation"; r.safeguard = "enabled"
        r.detailed = true
        r.partitions = [
            Partition(bsdName: "disk9s1", name: L("Conteneur APFS"), kind: L("Conteneur APFS"), size: 8_001_563_222_016, mounted: false, level: 1),
            Partition(bsdName: "disk10s1", name: "Archive", kind: "APFS · Data", size: 8_001_563_222_016, mounted: true, level: 2),
            Partition(bsdName: "disk10s2", name: "Projects", kind: "APFS · Data", size: 8_001_563_222_016, mounted: true, level: 2),
        ]
        return [r]
    }

    /// SoftRAID's own log, invented.
    static var raidLog: [RaidLogLine] {
        let now = Date()
        var lines: [(Double, String, String)] = [
            (120, "Application", "The volume create command for the volume \"Archive\" (disk9) completed successfully."),
            (120, "Driver", "The volume \"Archive\" (disk9) was mounted."),
            (23.2, "Application", "The volume validate command for the volume \"Archive\" (disk9) was started."),
            (23, "Application", "The volume validate command for the volume \"Archive\" (disk9) completed successfully. No errors were found."),
            (6, "Driver", "SoftRAID driver loaded."),
            (6, "Monitor", "Launching application: SoftRAID Monitor."),
            (6, "Driver", "The volume \"Archive\" (disk9) was mounted."),
        ]
        if Prefs.demoStage == "degraded" {
            lines += [
                (0.05, "Driver", "A disk (disk5) for the volume \"Archive\" (disk9) encountered a read error. The volume is now out of sync."),
                (0.04, "Driver", "3 I/O errors were recorded on disk5, a secondary disk of the volume \"Archive\" (disk9)."),
                (0.04, "Monitor", "The volume \"Archive\" (disk9) is degraded and needs to be rebuilt."),
            ]
        }
        return lines.enumerated().map { i, l in
            RaidLogLine(id: i, date: now.addingTimeInterval(-l.0 * 86_400), source: l.1, text: l.2)
        }.reversed()
    }

    private static func hdd(hours: UInt64, realloc: UInt64, pending: UInt64, temp: UInt64) -> [RawATA] {
        [
            RawATA(id: 1, flags: 0x0F, value: 82, worst: 64, threshold: 44, raw: 148_220_112),
            RawATA(id: 3, flags: 0x03, value: 91, worst: 90, threshold: 0, raw: 0),
            RawATA(id: 4, flags: 0x32, value: 100, worst: 100, threshold: 20, raw: 318),
            RawATA(id: 5, flags: 0x33, value: realloc > 0 ? 97 : 100, worst: realloc > 0 ? 97 : 100, threshold: 10, raw: realloc),
            RawATA(id: 7, flags: 0x0F, value: 88, worst: 60, threshold: 45, raw: 612_004_118),
            RawATA(id: 9, flags: 0x32, value: UInt64(100) > hours / 876 ? Int(100 - hours / 876) : 1, worst: 64, threshold: 0, raw: hours),
            RawATA(id: 10, flags: 0x13, value: 100, worst: 100, threshold: 97, raw: 0),
            RawATA(id: 12, flags: 0x32, value: 100, worst: 100, threshold: 20, raw: 304),
            RawATA(id: 187, flags: 0x32, value: 100, worst: 100, threshold: 0, raw: 0),
            RawATA(id: 188, flags: 0x32, value: 100, worst: 100, threshold: 0, raw: 0),
            RawATA(id: 190, flags: 0x22, value: Int(100 - temp), worst: 52, threshold: 40, raw: temp),
            RawATA(id: 193, flags: 0x32, value: 96, worst: 96, threshold: 0, raw: 8_412),
            RawATA(id: 194, flags: 0x22, value: Int(temp), worst: 48, threshold: 0, raw: temp),
            RawATA(id: 197, flags: 0x12, value: 100, worst: 100, threshold: 0, raw: pending),
            RawATA(id: 198, flags: 0x10, value: 100, worst: 100, threshold: 0, raw: 0),
            RawATA(id: 199, flags: 0x3E, value: 200, worst: 200, threshold: 0, raw: 0),
            RawATA(id: 240, flags: 0x00, value: 100, worst: 253, threshold: 0, raw: hours * 3 / 4),
            RawATA(id: 241, flags: 0x00, value: 100, worst: 253, threshold: 0, raw: 61_204_118_220),
            RawATA(id: 242, flags: 0x00, value: 100, worst: 253, threshold: 0, raw: 204_118_220_441),
        ]
    }

    static var events: [JournalEvent] {
        let now = Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        let hdd = "Larkspur IronVault 8TB", ssd = "Bluefinch S500 1TB"
        var raid: [JournalEvent] = [
            JournalEvent(date: ago(120), driveID: "raid:DEMO0000RAID0001", model: "Archive", text: L("Volume RAID détecté — état : %@", L("Normal")), severity: .good),
        ]
        if Prefs.demoStage == "degraded" {
            raid.insert(JournalEvent(date: ago(0.05), driveID: "raid:DEMO0000RAID0001", model: "Archive", text: L("État : %@ → %@", L("Normal"), L("Dégradé")), severity: .warning), at: 0)
            raid.insert(JournalEvent(date: ago(0.04), driveID: "raid:DEMO0000RAID0001", model: "Archive", text: L("%@ : %@ → %@", L("Erreurs d'entrée/sortie"), "0", "3"), severity: .warning), at: 0)
        }
        return raid + [
            JournalEvent(date: ago(0.1), driveID: "demo4", model: ssd, text: L("État : %@ → %@", Health.warning.label, Health.failing.label), severity: .failing),
            JournalEvent(date: ago(2), driveID: "demo3", model: hdd, text: L("%@ : %@ → %@", HealthRules.ataName(197), "0", "8"), severity: .warning),
            JournalEvent(date: ago(9), driveID: "demo3", model: hdd, text: L("%@ : %@ → %@", HealthRules.ataName(5), "16", "24"), severity: .warning),
            JournalEvent(date: ago(23), driveID: "demo4", model: ssd, text: L("État : %@ → %@", Health.good.label, Health.warning.label), severity: .warning),
            JournalEvent(date: ago(31), driveID: "demo3", model: hdd, text: L("%@ : %@ → %@", HealthRules.ataName(5), "0", "16"), severity: .warning),
            JournalEvent(date: ago(31), driveID: "demo3", model: hdd, text: L("État : %@ → %@", Health.good.label, Health.warning.label), severity: .warning),
            JournalEvent(date: ago(120), driveID: "demo2", model: hdd, text: L("Disque détecté — état : %@", Health.good.label), severity: .good),
            JournalEvent(date: ago(120), driveID: "demo1", model: "Wrenfield NV2 Pro 2TB", text: L("Disque détecté — état : %@", Health.good.label), severity: .good),
        ]
    }
}
