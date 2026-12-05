import CoreGraphics
import Foundation

/// Keeps hard drives from spinning down while the Mac is in use.
///
/// Some drives (NAS models above all) park themselves after a few idle
/// minutes on their own, and every access then waits for them to spin up
/// again. Vigie cannot change that timer, but it can keep it from running
/// out: at a regular interval it reads a small hidden file on each volume
/// of the drives chosen in the settings, straight from the disk, cache bypassed. It stops as soon
/// as the keyboard and mouse have been idle for a while, so the drives still
/// sleep when nobody is there.
final class KeepAwake {
    static let shared = KeepAwake()
    static let fileName = ".vigie-keepawake"
    /// Without any input for this long, the drives are left to sleep.
    static let idleLimit: Double = 600

    struct Target: Hashable {
        let path: String
        /// A RAID volume: the read must be wide enough to reach every member disk.
        let wide: Bool
    }

    static var enabled: Bool { !Prefs.demo && Prefs.flag("keepAwake", default: false) }
    static var seconds: Int {
        let s = UserDefaults.standard.integer(forKey: "keepAwakeSeconds")
        return s > 0 ? max(15, s) : 60
    }

    private let queue = DispatchQueue(label: "app.vigie.keepawake", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var targets: [Target] = []
    private var created: Set<String> = []

    /// Called after each reading and when the settings change. `all` lists
    /// every volume that could be chosen, so that files left on volumes that
    /// are no longer kept awake get removed.
    func update(targets wanted: [Target], all: [Target]) {
        let on = Self.enabled
        let seconds = Self.seconds
        queue.async {
            let new = on ? wanted : []
            // One clean-up when a volume stops being kept awake and one at
            // launch, not one per reading, which would itself wake the drives.
            for t in Set(all + self.targets) where !new.contains(t) && (self.targets.contains(t) || !self.cleaned) {
                self.remove(t)
            }
            if !all.isEmpty { self.cleaned = true }
            let changed = new != self.targets
            self.targets = new
            guard changed || self.timer == nil || seconds != self.armed else { return }
            self.arm(seconds)
        }
    }

    private var armed = 0
    private var cleaned = false

    private func arm(_ seconds: Int) {
        timer?.cancel()
        timer = nil
        armed = seconds
        guard !targets.isEmpty else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: .seconds(seconds), leeway: .seconds(max(1, seconds / 6)))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func tick() {
        // Any keyboard, mouse or trackpad event of the session counts as presence.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard idle < Self.idleLimit else { return }
        for t in targets { touch(t) }
    }

    private func file(_ t: Target) -> String { (t.path as NSString).appendingPathComponent(Self.fileName) }

    private func remove(_ t: Target) {
        try? FileManager.default.removeItem(atPath: file(t))
        created.remove(t.path)
    }

    /// Reads the hidden file of a volume from the disk itself.
    private func touch(_ t: Target) {
        let path = file(t)
        // 32 MB spans every member of a RAID set whatever its stripe size; one block is enough for a single drive.
        let size = t.wide ? 32 << 20 : 1 << 20
        if !created.contains(t.path) {
            let have = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue
            if have != size {
                // Real bytes, not a hole: a file system answers a read in a hole without touching the disk.
                var bytes = [UInt8](repeating: 0, count: size)
                for i in stride(from: 0, to: size, by: 512) { bytes[i] = UInt8(truncatingIfNeeded: i >> 9 | 1) }
                guard FileManager.default.createFile(atPath: path, contents: Data(bytes)) else { return }
            }
            created.insert(t.path)
        }
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { created.remove(t.path); return }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        // F_NOCACHE alone still answers from pages already in memory (the
        // file was just written, or read by something else): drop them first.
        if let map = mmap(nil, size, PROT_READ, MAP_SHARED, fd, 0), map != MAP_FAILED {
            msync(map, size, MS_INVALIDATE)
            munmap(map, size)
        }
        let chunk = 1 << 20
        var buffer: UnsafeMutableRawPointer?
        guard posix_memalign(&buffer, 16_384, chunk) == 0, let buffer else { return }
        defer { free(buffer) }
        var offset: off_t = 0
        let end = off_t(t.wide ? size : 65_536)
        while offset < end {
            let n = pread(fd, buffer, min(chunk, Int(end - offset)), offset)
            if n <= 0 { break }
            offset += off_t(n)
        }
    }
}
