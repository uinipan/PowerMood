import AppKit

struct ProcessUsage {
    let pid: Int32
    let started: UInt64
    let cpu: UInt64
    let wakes: UInt64
    let diskRead: UInt64
    let diskWrite: UInt64
    let path: String
    let name: String
}
struct UsageSnapshot {
    let uptime: Double
    let processes: [Int32: ProcessUsage]
    let total: Int
}
struct AppUsage {
    let name: String
    let app: Bool
    var cpu = 0.0
    var wakes = 0.0
    var disk = 0.0
    var processes = 0
}
enum EnergyCheck {
    // proc_pid_rusage CPU counters are Mach absolute time, including on Apple silicon.
    static let nanosecondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()
    static func cpuNanoseconds(_ ticks: UInt64) -> UInt64 {
        UInt64(Double(ticks) * nanosecondsPerTick)
    }
    static func appPath(_ executable: String) -> String? {
        // Pick the outer app, so Chrome/Electron helpers count towards their application.
        guard let range = executable.range(of: ".app/") else { return nil }
        return String(executable[..<range.lowerBound]) + ".app"
    }
    static func snapshot() -> UsageSnapshot {
        var capacity = max(1024, Int(proc_listallpids(nil, 0)) + 256)
        var ids: [Int32] = []
        var count = 0
        for _ in 0..<3 {
            ids = [Int32](repeating: 0, count: capacity)
            count = Int(ids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) })
            if count < capacity { break }
            capacity *= 2
        }
        var processes: [Int32: ProcessUsage] = [:]
        for pid in ids.prefix(max(0, min(count, ids.count))) where pid > 0 {
            var info = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            guard result == 0 else { continue }
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = path.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
            let executable = length > 0 ? String(cString: path) : ""
            var name = [CChar](repeating: 0, count: 256)
            let named = name.withUnsafeMutableBytes { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
            processes[pid] = ProcessUsage(pid: pid, started: info.ri_proc_start_abstime,
                cpu: cpuNanoseconds(info.ri_user_time &+ info.ri_system_time), wakes: info.ri_pkg_idle_wkups,
                diskRead: info.ri_diskio_bytesread, diskWrite: info.ri_diskio_byteswritten,
                path: executable, name: named > 0 ? String(cString: name) : localized("进程 \(pid)", "Process \(pid)"))
        }
        return UsageSnapshot(uptime: ProcessInfo.processInfo.systemUptime, processes: processes, total: max(0, count))
    }
    static func compare(_ first: UsageSnapshot, _ last: UsageSnapshot) -> [AppUsage] {
        let seconds = last.uptime - first.uptime
        guard seconds > 0 else { return [] }
        var groups: [String: AppUsage] = [:]
        for (pid, current) in last.processes {
            guard pid != getpid(), let previous = first.processes[pid], previous.started == current.started,
                  previous.path == current.path, current.cpu >= previous.cpu,
                  current.wakes >= previous.wakes, current.diskRead >= previous.diskRead,
                  current.diskWrite >= previous.diskWrite else { continue }
            let path = appPath(current.path)
            let key = path ?? (current.path.isEmpty ? "pid:\(pid)" : current.path)
            let name = path.map { app in
                let bundle = Bundle(path: app)
                return (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? URL(fileURLWithPath: app).deletingPathExtension().lastPathComponent
            } ?? current.name
            var row = groups[key] ?? AppUsage(name: name, app: path != nil)
            row.cpu += Double(current.cpu - previous.cpu) / 1_000_000_000 / seconds * 100
            row.wakes += Double(current.wakes - previous.wakes) / seconds
            row.disk += (Double(current.diskRead - previous.diskRead) + Double(current.diskWrite - previous.diskWrite)) / seconds / 1_048_576
            row.processes += 1
            groups[key] = row
        }
        return groups.values.sorted { $0.cpu == $1.cpu ? $0.name < $1.name : $0.cpu > $1.cpu }
    }
}

func visibleUsage(_ rows: [AppUsage], all: Bool, metric: Int) -> [AppUsage] {
    let sorted = rows.filter { all || $0.app }.sorted {
        let lhs = metric == 1 ? $0.wakes : metric == 2 ? $0.disk : $0.cpu
        let rhs = metric == 1 ? $1.wakes : metric == 2 ? $1.disk : $1.cpu
        return lhs == rhs ? $0.name < $1.name : lhs > rhs
    }
    return all ? sorted : Array(sorted.prefix(5))
}
