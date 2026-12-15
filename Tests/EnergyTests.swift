import AppKit
import UserNotifications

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
    check(controller.window?.title.contains(localized("耗电应用检查", "Energy check")) == true, "应用检查窗口创建")
    controller.preparePreview()
    check(controller.numberOfRows(in: controller.table) == 5 && controller.sort.isHidden && controller.table.tableColumns[2].isHidden, "检查窗口默认五项和两列")
    controller.allButton.performClick(nil)
    check(controller.numberOfRows(in: controller.table) == 7, "查看全部按钮展开列表")
    controller.metricsButton.performClick(nil)
    check(!controller.sort.isHidden && !controller.table.tableColumns[2].isHidden, "更多指标按钮显示额外列与排序")
    check(controller.table.tableColumns[2].width >= 90 && controller.table.tableColumns[3].width >= 100, "展开更多指标后保留可读列宽")
    check(!controller.status.isHidden, "更多指标保留采样状态")
    controller.sort.selectItem(at: 2); controller.sortRows()
    let firstCell = controller.tableView(controller.table, viewFor: controller.table.tableColumns[0], row: 0) as? NSTextField
    check(firstCell?.stringValue == localized("日历", "Calendar"), "窗口磁盘排序更新可见行")
    controller.metricsButton.performClick(nil)
    check(controller.sort.indexOfSelectedItem == 0 && controller.table.tableColumns[2].isHidden, "收起更多指标恢复 CPU 排序")
    controller.close()
}
