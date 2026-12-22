import AppKit

/// Launch timeline for performance work. Silent unless LEAF_TIMING is set to a file path:
/// each mark is appended there as "<ms since the process started> <unix time in ms> <label>".
/// Usage: LEAF_TIMING=/path/log Leaf.app/Contents/MacOS/Leaf file.md
enum LaunchTiming {
    private static let path = ProcessInfo.processInfo.environment["LEAF_TIMING"]
    static let enabled = path != nil

    /// Wall-clock time the kernel started this process, so dyld and pre-main work count too.
    private static let start: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &info, &size, nil, 0)
        let t = info.kp_proc.p_starttime
        return Double(t.tv_sec) + Double(t.tv_usec) / 1e6
    }()

    static func mark(_ label: String) {
        guard let path else { return }
        let now = Date().timeIntervalSince1970
        let line = String(format: "%7.1f %.1f %@\n", (now - start) * 1000, now * 1000, label)
        if let f = fopen(path, "a") { fputs(line, f); fclose(f) }
    }
}
