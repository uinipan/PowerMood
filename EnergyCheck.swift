import AppKit
import Darwin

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
                path: executable, name: named > 0 ? String(cString: name) : "进程 \(pid)")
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

final class EnergyCheckController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let status = NSTextField(labelWithString: "")
    private let refresh = NSButton(title: "重新检查", target: nil, action: nil)
    fileprivate let sort = NSPopUpButton(frame: .zero, pullsDown: false)
    fileprivate let table = NSTableView()
    fileprivate let allButton = NSButton(checkboxWithTitle: "查看全部", target: nil, action: nil)
    fileprivate let metricsButton = NSButton(checkboxWithTitle: "更多指标", target: nil, action: nil)
    private var visibleRows: [AppUsage] = []
    private let queue = DispatchQueue(label: "local.powermood.energy-check", qos: .utility)
    private var rows: [AppUsage] = []
    private var checking = false
    private var didLoad = false
    private var run = UUID()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 470),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "PowerMood · 耗电应用检查"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let view = window.contentView!
        func label(_ text: String, _ frame: NSRect, _ size: CGFloat, secondary: Bool = false) {
            let field = NSTextField(wrappingLabelWithString: text)
            field.frame = frame; field.font = .systemFont(ofSize: size)
            field.textColor = secondary ? .secondaryLabelColor : .labelColor; view.addSubview(field)
        }
        label("哪些应用值得留意？", NSRect(x: 24, y: 418, width: 440, height: 28), 21)
        label("采样约 3 秒，合并应用的辅助进程；仅在你检查时采样。", NSRect(x: 24, y: 388, width: 690, height: 24), 12, secondary: true)
        sort.frame = NSRect(x: 24, y: 346, width: 175, height: 28)
        sort.addItems(withTitles: ["按 CPU 占用排序", "按系统唤醒排序", "按磁盘读写排序"])
        sort.target = self; sort.action = #selector(sortRows); view.addSubview(sort)
        status.frame = NSRect(x: 24, y: 350, width: 420, height: 20)
        status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor; view.addSubview(status)
        let scroll = NSScrollView(frame: NSRect(x: 24, y: 135, width: 692, height: 203))
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for (key, title, width) in [("name", "应用 / 后台进程", 266.0), ("cpu", "CPU", 90.0),
                                    ("wakes", "唤醒/秒", 95.0), ("disk", "读写 MB/秒", 110.0), ("count", "进程数", 80.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = title; column.width = width; column.resizingMask = .userResizingMask; table.addTableColumn(column)
        }
        table.delegate = self; table.dataSource = self; table.rowHeight = 27
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table; view.addSubview(scroll)
        label("CPU 100% ≈ 占满一个核心，多核可超过 100%。唤醒指唤醒空闲处理器。\n这些是耗电排查线索，非实际瓦数；GPU、屏幕、网络等耗电未完整计入。", NSRect(x: 24, y: 73, width: 692, height: 47), 11, secondary: true)
        refresh.frame = NSRect(x: 590, y: 21, width: 126, height: 32)
        refresh.bezelStyle = .rounded; refresh.target = self; refresh.action = #selector(check)
        view.addSubview(refresh)
        let activity = NSButton(title: "打开活动监视器", target: self, action: #selector(openActivityMonitor))
        activity.frame = NSRect(x: 24, y: 21, width: 152, height: 32); activity.bezelStyle = .rounded
        view.addSubview(activity)
        for (button, x) in [(allButton, 465.0), (metricsButton, 580.0)] {
            button.frame = NSRect(x: x, y: 347, width: 115, height: 24)
            button.target = self; button.action = #selector(sortRows); view.addSubview(button)
        }
        sortRows()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        if !didLoad && !checking { check() }
    }
    @objc func check() {
        guard !checking else { return }
        checking = true; didLoad = true; refresh.isEnabled = false
        rows = []; visibleRows = []; table.reloadData(); status.stringValue = "正在观察应用活动，约 3 秒…"
        run = UUID(); let token = run
        queue.async { [weak self] in
            let first = EnergyCheck.snapshot()
            self?.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                let last = EnergyCheck.snapshot()
                let result = EnergyCheck.compare(first, last)
                DispatchQueue.main.async {
                    guard let self = self, self.run == token else { return }
                    self.rows = result; self.checking = false; self.refresh.isEnabled = true
                    let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
                    self.status.stringValue = result.isEmpty ? "未获取到可比较的数据，请重试或打开活动监视器" :
                        "\(time) · 可读取 \(last.processes.count)/\(last.total) 个进程（部分受系统保护）"
                    self.sortRows()
                }
            }
        }
    }
    @objc func sortRows() {
        let more = metricsButton.state == .on
        sort.isHidden = !more; status.isHidden = more
        if !more { sort.selectItem(at: 0) }
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            column.isHidden = !more && !["name", "cpu"].contains(key)
            if key == "name" { column.width = more ? 266 : 560 }
            if key == "cpu" { column.width = more ? 90 : 110 }
            if key == "wakes" { column.width = 95 }
            if key == "disk" { column.width = 110 }
            if key == "count" { column.width = 80 }
        }
        visibleRows = visibleUsage(rows, all: allButton.state == .on, metric: sort.indexOfSelectedItem)
        table.reloadData()
    }
    func preparePreview(expanded: Bool = false) {
        allButton.state = expanded ? .on : .off; metricsButton.state = expanded ? .on : .off
        rows = (0..<7).map { AppUsage(name: ["Safari", "Xcode", "邮件", "访达", "音乐", "备忘录", "日历"][$0], app: true, cpu: Double(7 - $0) * 3.2, wakes: Double(7 - $0), disk: Double($0) / 10, processes: 2) }
        status.stringValue = "演示数据 · CPU 占用前五的应用"
        sortRows()
    }
    @objc func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
    func numberOfRows(in tableView: NSTableView) -> Int { visibleRows.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let usage = visibleRows[row]
        let field = NSTextField(labelWithString: "")
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        switch tableColumn?.identifier.rawValue {
        case "cpu": field.stringValue = String(format: "%.1f%%", usage.cpu)
        case "wakes": field.stringValue = String(format: "%.1f", usage.wakes)
        case "disk": field.stringValue = String(format: "%.2f", usage.disk)
        case "count": field.stringValue = "\(usage.processes)"
        default:
            field.stringValue = usage.name
            field.textColor = usage.app ? .labelColor : .secondaryLabelColor
            field.toolTip = usage.app ? "应用（包含可读取的辅助进程）" : "系统或后台进程"
        }
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}

func energyCheckSelfTest() {
    func check(_ value: Bool, _ name: String) { precondition(value, name); print("PASS: " + name) }
    func process(_ pid: Int32, _ started: UInt64 = 1, _ cpu: UInt64 = 0, _ wakes: UInt64 = 0,
                 _ disk: UInt64 = 0, _ path: String = "/tmp/Example.app/Contents/MacOS/main") -> ProcessUsage {
        ProcessUsage(pid: pid, started: started, cpu: cpu, wakes: wakes, diskRead: disk, diskWrite: 0, path: path, name: "Example")
    }
    let first = UsageSnapshot(uptime: 10, processes: [11: process(11), 12: process(12, 1, 0, 0, 0, "/tmp/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")], total: 2)
    let last = UsageSnapshot(uptime: 12, processes: [
        11: process(11, 1, 2_000_000_000, 4, 2_097_152),
        12: process(12, 1, 1_000_000_000, 2, 0, "/tmp/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")], total: 2)
    let rows = EnergyCheck.compare(first, last)
    check(rows.count == 1 && rows[0].cpu == 150 && rows[0].processes == 2, "应用辅助进程合并、多核 CPU 可超过 100%")
    check(rows[0].wakes == 3 && rows[0].disk == 1, "唤醒及磁盘使用差值按秒换算")
    let reused = UsageSnapshot(uptime: 12, processes: [11: process(11, 2, 9_000_000_000), 13: process(13)], total: 2)
    check(EnergyCheck.compare(first, reused).isEmpty, "PID 复用与新进程不产生虚假高负载")
    let reset = UsageSnapshot(uptime: 12, processes: [11: process(11, 1, 0, 0)], total: 1)
    check(EnergyCheck.compare(last, reset).isEmpty, "时间未前进时忽略样本")
    let old = UsageSnapshot(uptime: 10, processes: [11: process(11, 1, 2_000_000_000)], total: 1)
    check(EnergyCheck.compare(old, reset).isEmpty, "计数器回退时忽略样本")
    check(EnergyCheck.appPath("/usr/libexec/test") == nil, "系统进程独立列出")
    var timebase = mach_timebase_info_data_t(); mach_timebase_info(&timebase)
    check(EnergyCheck.cpuNanoseconds(UInt64(timebase.denom) * 1000) == UInt64(timebase.numer) * 1000,
          "CPU 计数器按本机 Mach 时基换算，兼容 Apple silicon")
    let examples = (0..<7).map { AppUsage(name: "App \($0)", app: true, cpu: Double($0), wakes: Double(7 - $0), disk: Double($0)) } + [AppUsage(name: "daemon", app: false, cpu: 100)]
    check(visibleUsage(examples, all: false, metric: 0).map(\.name) == ["App 6", "App 5", "App 4", "App 3", "App 2"], "默认 CPU 前五应用，排除后台进程")
    check(visibleUsage(examples, all: true, metric: 0).first?.name == "daemon" && visibleUsage(examples, all: true, metric: 0).count == 8, "查看全部包含后台与全部应用")
    check(visibleUsage(examples, all: false, metric: 1).first?.name == "App 0" && visibleUsage(examples, all: false, metric: 2).first?.name == "App 6", "更多指标按唤醒与磁盘排序")
    let controller = EnergyCheckController()
    check(controller.window?.title.contains("耗电应用检查") == true, "应用检查窗口创建")
    controller.preparePreview()
    check(controller.numberOfRows(in: controller.table) == 5 && controller.sort.isHidden && controller.table.tableColumns[2].isHidden, "检查窗口默认五项和两列")
    controller.allButton.performClick(nil)
    check(controller.numberOfRows(in: controller.table) == 7, "查看全部按钮展开列表")
    controller.metricsButton.performClick(nil)
    check(!controller.sort.isHidden && !controller.table.tableColumns[2].isHidden, "更多指标按钮显示额外列与排序")
    check(controller.table.tableColumns[2].width >= 90 && controller.table.tableColumns[3].width >= 100, "展开更多指标后保留可读列宽")
    controller.sort.selectItem(at: 2); controller.sortRows()
    let firstCell = controller.tableView(controller.table, viewFor: controller.table.tableColumns[0], row: 0) as? NSTextField
    check(firstCell?.stringValue == "日历", "窗口磁盘排序更新可见行")
    controller.metricsButton.performClick(nil)
    check(controller.sort.indexOfSelectedItem == 0 && controller.table.tableColumns[2].isHidden, "收起更多指标恢复 CPU 排序")
    controller.close()
}
