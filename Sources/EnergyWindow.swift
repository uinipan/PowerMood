import AppKit

final class EnergyCheckController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    let status = NSTextField(labelWithString: "")
    private let refresh = NSButton(title: localized("重新检查", "Check again"), target: nil, action: nil)
    let sort = NSPopUpButton(frame: .zero, pullsDown: false)
    let table = NSTableView()
    let allButton = NSButton(checkboxWithTitle: localized("查看全部", "Show all"), target: nil, action: nil)
    let metricsButton = NSButton(checkboxWithTitle: localized("更多指标", "More metrics"), target: nil, action: nil)
    private var visibleRows: [AppUsage] = []
    private let queue = DispatchQueue(label: "local.powermood.energy-check", qos: .utility)
    private var rows: [AppUsage] = []
    private var checking = false
    private var run = UUID()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 524),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = localized("PowerMood · 耗电应用检查", "PowerMood · Energy check")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let view = window.contentView!
        func label(_ text: String, _ frame: NSRect, _ size: CGFloat, secondary: Bool = false) {
            let field = NSTextField(wrappingLabelWithString: text)
            field.frame = frame; field.font = .systemFont(ofSize: size)
            field.textColor = secondary ? .secondaryLabelColor : .labelColor; view.addSubview(field)
        }
        label(localized("应用资源占用", "App activity"), NSRect(x: 24, y: 472, width: 440, height: 28), 21)
        label(localized("默认显示占用最高的 5 个应用。查看全部可包含后台进程。", "Top five apps by selected metric. Show all includes background processes."), NSRect(x: 24, y: 442, width: 690, height: 24), 12, secondary: true)
        sort.frame = NSRect(x: 24, y: 401, width: 175, height: 28)
        sort.addItems(withTitles: [localized("按 CPU 占用排序", "Sort by CPU"), localized("按系统唤醒排序", "Sort by wakeups"), localized("按磁盘读写排序", "Sort by disk I/O")])
        sort.target = self; sort.action = #selector(sortRows); view.addSubview(sort)
        status.frame = NSRect(x: 24, y: 371, width: 690, height: 20)
        status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor; view.addSubview(status)
        let scroll = NSScrollView(frame: NSRect(x: 24, y: 135, width: 692, height: 230))
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for (key, title, width) in [("name", localized("应用 / 后台进程", "App / process"), 240.0), ("cpu", "CPU", 90.0),
                                    ("wakes", localized("唤醒/秒", "Wakeups/s"), 95.0), ("disk", localized("读写 MB/秒", "Disk MB/s"), 110.0), ("count", localized("进程数", "Processes"), 96.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = title; column.width = width; column.resizingMask = .userResizingMask; table.addTableColumn(column)
        }
        table.delegate = self; table.dataSource = self; table.rowHeight = 27
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table; view.addSubview(scroll)
        label(localized("CPU 100% ≈ 占满一个核心，多核可超过 100%。唤醒指唤醒空闲处理器。\n这些是耗电排查线索，非实际瓦数；GPU、屏幕、网络等耗电未完整计入。", "100% CPU uses one core. Wakeups bring an idle processor back to work.\nThese metrics do not measure watts or fully account for GPU, display and network use."), NSRect(x: 24, y: 73, width: 692, height: 47), 11, secondary: true)
        refresh.frame = NSRect(x: 590, y: 21, width: 126, height: 32)
        refresh.keyEquivalent = "r"; refresh.keyEquivalentModifierMask = .command
        refresh.bezelStyle = .rounded; refresh.target = self; refresh.action = #selector(check)
        view.addSubview(refresh)
        let activity = NSButton(title: localized("打开活动监视器", "Open Activity Monitor"), target: self, action: #selector(openActivityMonitor))
        activity.frame = NSRect(x: 24, y: 21, width: 186, height: 32); activity.bezelStyle = .rounded
        view.addSubview(activity)
        for (button, x) in [(allButton, 465.0), (metricsButton, 596.0)] {
            button.frame = NSRect(x: x, y: 402, width: 115, height: 24)
            button.target = self; button.action = #selector(sortRows); view.addSubview(button)
        }
        sortRows()
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func present() {
        showWindow(nil); NSApp.activate(ignoringOtherApps: true)
        if !checking { check() }
    }
    @objc func check() {
        guard !checking else { return }
        checking = true; refresh.isEnabled = false
        status.stringValue = localized("正在观察应用活动，约 3 秒…", "Sampling for 3 seconds…")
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
                    self.status.stringValue = result.isEmpty ? localized("未获取到可比较的数据，请重试或打开活动监视器", "No comparable data. Try again or open Activity Monitor.") :
                        localized("\(time) · 可读取 \(last.processes.count)/\(last.total) 个进程（部分受系统保护）", "\(time) · \(last.processes.count)/\(last.total) processes readable. Some are protected by macOS.")
                    self.sortRows()
                }
            }
        }
    }
    @objc func sortRows() {
        let more = metricsButton.state == .on
        sort.isHidden = !more; status.isHidden = false
        if !more { sort.selectItem(at: 0) }
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            column.isHidden = !more && !["name", "cpu"].contains(key)
            if key == "name" { column.width = more ? 240 : 540 }
            if key == "cpu" { column.width = more ? 90 : 110 }
            if key == "wakes" { column.width = 95 }
            if key == "disk" { column.width = 110 }
            if key == "count" { column.width = 96 }
        }
        visibleRows = visibleUsage(rows, all: allButton.state == .on, metric: sort.indexOfSelectedItem)
        table.reloadData()
        if !visibleRows.isEmpty { table.scrollRowToVisible(0) }
    }
    func preparePreview(expanded: Bool = false) {
        allButton.state = expanded ? .on : .off; metricsButton.state = expanded ? .on : .off
        let names = ["Safari", "Xcode", localized("邮件", "Mail"), localized("访达", "Finder"), localized("音乐", "Music"), localized("备忘录", "Notes"), localized("日历", "Calendar")]
        rows = names.enumerated().map { index, name in
            AppUsage(name: name, app: true, cpu: Double(7 - index) * 3.2,
                     wakes: Double(7 - index), disk: Double(index) / 10, processes: 2)
        }
        status.stringValue = localized("演示数据 · 采样 3 秒", "Sample data · 3 seconds")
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
            field.toolTip = usage.app ? localized("应用（包含可读取的辅助进程）", "App including readable helpers") : localized("系统或后台进程", "Background or system process")
        }
        if tableColumn?.identifier.rawValue == "name" { field.toolTip = usage.name + " · " + (field.toolTip ?? "") }
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}
