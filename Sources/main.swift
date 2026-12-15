import AppKit

if CommandLine.arguments.contains("--ui-preview") {
    do { try uiPreviews() } catch { fatalError(localized("预览失败: \(error)", "Preview failed: \(error)")) }
} else if CommandLine.arguments.contains("--self-test") { selfTest() }
else if CommandLine.arguments.contains("--energy-check") {
    let first = EnergyCheck.snapshot()
    Thread.sleep(forTimeInterval: 3)
    let last = EnergyCheck.snapshot()
    let rows = EnergyCheck.compare(first, last)
    print(localized("可读取 \(last.processes.count)/\(last.total) 个进程，按 CPU 占用排序（非瓦数）", "\(last.processes.count)/\(last.total) processes readable, sorted by CPU usage"))
    for row in rows.prefix(12) {
        print(String(format: localized("%@ · CPU %.1f%% · 唤醒 %.1f/秒 · 磁盘 %.2f MB/秒 · %d 进程", "%@ · CPU %.1f%% · %.1f wakes/s · %.2f MB/s · %d processes"), row.name, row.cpu, row.wakes, row.disk, row.processes))
    }
} else if CommandLine.arguments.contains("--snapshot") {
    if let p = readPower() { print(localized("状态: \(p.state.rawValue), 电量: \(integer(p.soc))%, 电池功率: \(fmt(p.watts))W, 温度: \(fmt(p.temperature))°C, 健康度: \(fmt(p.health))%, 输入: \(fmt(p.input))W, 负载: \(fmt(p.load))W, PD: \(integer(p.adapter?.watts))W", "State: \(String(describing: p.state)), level: \(integer(p.soc))%, battery: \(fmt(p.watts))W, temperature: \(fmt(p.temperature))°C, health: \(fmt(p.health))%, input: \(fmt(p.input))W, load: \(fmt(p.load))W, PD: \(integer(p.adapter?.watts))W")) }
    else { print(localized("电池数据暂不可用", "Battery unavailable")) }
} else {
    let app = NSApplication.shared
    // 避免从构建目录和安装目录同时启动两份。
    let duplicates = NSRunningApplication.runningApplications(withBundleIdentifier: "org.powermood.PowerMood").filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if duplicates.isEmpty {
        let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
}
