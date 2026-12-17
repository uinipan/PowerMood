// PowerMon — 原生菜单栏电池与电源监控，macOS 12+
import AppKit
import IOKit
import UserNotifications

func number(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber else { return nil }
    // IORegistry 把负电流作为 UInt64 的补码输出。
    return Int(Int64(bitPattern: n.uint64Value))
}
func flag(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }
func positive(_ value: Any?) -> Int? { guard let n = number(value), n > 0 else { return nil }; return n }
func fmt(_ value: Double?, _ format: String = "%.1f") -> String {
    value.map { String(format: format, $0) } ?? "未知"
}
func integer(_ value: Int?) -> String { value.map(String.init) ?? "未知" }

struct PDO { let index: Int; let voltage: Int; let current: Int }
struct Adapter {
    let voltage: Int?; let current: Int?; let watts: Int?; let index: Int?; let pdo: [PDO]
}
enum BatteryState: String {
    case charging = "⚡ 充电中", full = "🔌 已充满", plugged = "🔌 接通电源 · 未充电"
    case discharging = "🔋 使用电池", unknown = "电源状态未知"
}
struct Power {
    let soc: Int?; let voltage: Int?; let current: Int?; let temperature: Double?
    let cycles: Int?; let design: Int?; let full: Int?; let remaining: Int?
    let external: Bool?; let state: BatteryState; let adapter: Adapter?
    let input: Double?; let load: Double?
    var watts: Double? {
        guard let v = voltage, let a = current else { return nil }
        return Double(v) * Double(a) / 1_000_000
    }
    var health: Double? {
        guard let f = full, let d = design else { return nil }
        return Double(f) / Double(d) * 100
    }
}
func parsePower(_ p: [String: Any]) -> Power? {
    guard flag(p["BatteryInstalled"]) != false,
          p["Voltage"] != nil || p["AppleRawBatteryVoltage"] != nil else { return nil }
    let external = flag(p["ExternalConnected"])
    let current = number(p["InstantAmperage"]) ?? number(p["Amperage"])
    let state: BatteryState
    if external == true {
        if flag(p["FullyCharged"]) == true { state = .full }
        else if flag(p["IsCharging"]) == true || (flag(p["IsCharging"]) == nil && (current ?? 0) > 50) { state = .charging }
        else { state = .plugged }
    } else { state = external == false ? .discharging : .unknown }
    let rawAdapters = p["AppleRawAdapterDetails"] as? [[String: Any]] ?? []
    // 多个适配器优先选择当前选中的条目。
    let selected = number(p["BestAdapterIndex"]) ?? 0
    let a = (p["AdapterDetails"] as? [String: Any]) ?? (rawAdapters.indices.contains(selected) ? rawAdapters[selected] : rawAdapters.first)
    let adapter = a.map { d in
        Adapter(voltage: positive(d["AdapterVoltage"]), current: positive(d["Current"]),
                watts: positive(d["Watts"]), index: number(d["UsbHvcHvcIndex"]),
                pdo: (d["UsbHvcMenu"] as? [[String: Any]] ?? []).compactMap { row in
                    guard let i = number(row["Index"]), let v = positive(row["MaxVoltage"]), let c = positive(row["MaxCurrent"]) else { return nil }
                    return PDO(index: i, voltage: v, current: c)
                }.sorted { $0.index < $1.index })
    }
    let t = p["PowerTelemetryData"] as? [String: Any] ?? [:]
    let soc = number(p["CurrentCapacity"]).flatMap { (0...100).contains($0) ? $0 : nil }
    return Power(soc: soc, voltage: positive(p["AppleRawBatteryVoltage"]) ?? positive(p["Voltage"]),
                 current: current, temperature: number(p["Temperature"]).map { Double($0) / 100 },
                 cycles: number(p["CycleCount"]), design: positive(p["DesignCapacity"]),
                 full: positive(p["NominalChargeCapacity"]) ?? positive(p["AppleRawMaxCapacity"]),
                 remaining: number(p["AppleRawCurrentCapacity"]), external: external, state: state,
                 adapter: adapter, input: number(t["SystemPowerIn"]).map { Double($0) / 1000 },
                 load: number(t["SystemLoad"]).map { Double($0) / 1000 })
}
func properties(_ entry: io_registry_entry_t) -> [String: Any]? {
    var result: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(entry, &result, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
    return result?.takeRetainedValue() as? [String: Any]
}
func readPower() -> Power? {
    let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    guard entry != 0 else { return nil }
    defer { IOObjectRelease(entry) }
    return properties(entry).flatMap(parsePower)
}
enum StatusPresets {
    static let names = ["颜色：🔴 → 🟡 → 🟢", "电池天气：🪫 → 🌤️ → 🔋", "心情：😴 → 🙂 → 😎"]
    static let levels = [["🔴", "🟡", "🟢"], ["🪫", "🌤️", "🔋"], ["😴", "🙂", "😎"]]
    // 每行只提供对应状态的标记；自定义文字仍可直接输入。
    static let choices = [
        ["🔴", "🪫", "😴", "低"],
        ["🟡", "🌤️", "🙂", "中"],
        ["🟢", "🔋", "😎", "高"],
        ["⚡", "充", "充电中"],
        ["🔌", "接电", "未充电"],
        ["✅", "满", "已充满"],
        ["⚪", "❔", "未知"]
    ]
}
struct StatusPreferences: Codable {
    var low = 20
    var high = 80
    var lowText = "🔴"
    var middleText = "🟡"
    var highText = "🟢"
    var charging = "⚡"
    var plugged = "🔌"
    var full = "✅"
    var unknown = "⚪"
    var valid: Bool {
        (0...99).contains(low) && (1...100).contains(high) && low < high &&
        [lowText, middleText, highText, unknown].allSatisfy { !$0.isEmpty && Self.validText($0) } &&
        [charging, plugged, full].allSatisfy(Self.validText)
    }
    static func validText(_ text: String) -> Bool {
        text.count <= 8 && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    static func load(_ defaults: UserDefaults) -> StatusPreferences {
        guard let data = defaults.data(forKey: "customStatus"),
              let settings = try? JSONDecoder().decode(Self.self, from: data), settings.valid else { return Self() }
        return settings
    }
    func save(_ defaults: UserDefaults) throws {
        guard valid else { throw NSError(domain: "PowerMon", code: 3, userInfo: [NSLocalizedDescriptionKey: "电量阈值或显示文字无效"]) }
        defaults.set(try JSONEncoder().encode(self), forKey: "customStatus")
    }
    func level(_ soc: Int?) -> String {
        guard let soc = soc else { return unknown }
        return soc <= low ? lowText : soc >= high ? highText : middleText
    }
    func state(_ power: Power?) -> String {
        guard let power = power else { return unknown }
        switch power.state {
        case .charging: return charging
        case .plugged: return plugged
        case .full: return full
        case .discharging: return "🔋"
        case .unknown: return "❔"
        }
    }
}

func batteryColor(_ power: Power?, settings: StatusPreferences = StatusPreferences()) -> NSColor {
    guard let soc = power?.soc else { return .systemGray }
    return soc <= settings.low ? .systemRed : soc >= settings.high ? .systemGreen : .systemYellow
}
func statusEmoji(_ power: Power?, settings: StatusPreferences = StatusPreferences()) -> String {
    guard let p = power else { return settings.unknown }
    return settings.state(p) + settings.level(p.soc)
}
// Battery power only: never substitute adapter input or input minus system load.
func batteryWatts(_ watts: Double?, unit: String = "W") -> String {
    guard let watts = watts, watts.isFinite else { return "—" + unit }
    let magnitude = (abs(watts) * 10).rounded() / 10
    return (watts < 0 && magnitude > 0 ? "−" : "") + String(format: "%.1f", magnitude) + unit
}
func statusTitle(_ power: Power?, settings: StatusPreferences, emoji: Bool,
                 showPower: Bool, showPercentage: Bool, warning: Bool = false) -> String {
    let state = power.map { ExternalDrainMonitor.draining($0) ? settings.plugged : settings.state($0) } ?? (emoji ? "" : settings.unknown)
    let restingFull = power?.state == .full && power?.watts.map { abs($0) < 0.1 } == true
    return (warning ? "⚠️" : "") + state + (showPower && !restingFull ? batteryWatts(power?.watts) : "") +
        (emoji ? settings.level(power?.soc) : "") +
        (showPercentage ? power?.soc.map { "\($0)%" } ?? "—%" : "")
}

func statusIcon(_ power: Power?, settings: StatusPreferences = StatusPreferences()) -> NSImage {
    let image = NSImage(size: NSSize(width: 12, height: 16))
    image.lockFocus()
    batteryColor(power, settings: settings).setFill()
    NSBezierPath(ovalIn: NSRect(x: 1, y: 3, width: 10, height: 10)).fill()
    image.unlockFocus()
    image.isTemplate = false
    return image
}

struct Sample { let date: Date; let watts: Double?; let current: Int?; let state: BatteryState }
func estimate(_ p: Power, _ samples: [Sample], now: Date) -> String {
    let recent = samples.filter { now.timeIntervalSince($0.date) <= 60 && $0.state == p.state }.compactMap(\.current)
    guard recent.count >= 3, let full = p.full else { return "预计时间：采集中 / 当前状态不适合估算" }
    let average = recent.map(Double.init).reduce(0, +) / Double(recent.count)
    let remaining = p.remaining.map(Double.init) ?? p.soc.map { Double(full) * Double($0) / 100 }
    guard let r = remaining else { return "预计时间：未知" }
    var hours: Double; var label: String
    if p.state == .charging && average > 50 { hours = max(0, Double(full) - r) / average; label = "充满约需" }
    else if p.state == .discharging && average < -50 { hours = max(0, r) / -average; label = "剩余续航约" }
    else { return "预计时间：当前电流过低或未充放电" }
    guard hours.isFinite && hours < 48 else { return "预计时间：暂无法可靠估算" }
    let minutes = Int((hours * 60).rounded())
    return "\(label) \(minutes / 60)小时\(minutes % 60)分钟（近一分钟平均电流估算）"
}
func spark(_ values: [Double?], charging: Bool) -> String {
    let levels = Array("▁▂▃▄▅▆▇█")
    let peak = max(1, values.compactMap { $0 }.map(abs).max() ?? 1)
    return String(values.map { value in
        guard let v = value else { return Character("·") }
        let magnitude = charging ? max(0, v) : max(0, -v)
        return levels[min(7, Int(magnitude / peak * 7))]
    })
}

// Pure state machine: no notifications, timers or preferences in the detection logic.
struct ExternalDrainMonitor {
    private var started: Date?
    private var previous: Date?
    private var count = 0
    private var lastAlert: Date?
    private var criticalAlerted = false
    private(set) var confirmed = false
    static func draining(_ power: Power?) -> Bool {
        // Ignore near-zero sensor noise; power is the battery's net power.
        power?.external == true && (power?.watts ?? 0) <= -0.1
    }
    mutating func resetContinuity() {
        started = nil; previous = nil; count = 0; confirmed = false
    }
    mutating func update(_ power: Power?, at date: Date, interval: Double) -> Bool {
        guard Self.draining(power) else {
            resetContinuity()
            // Missing data breaks continuity but must not defeat notification throttling.
            if let power = power, power.external == false || (power.watts ?? -1) >= 0 {
                lastAlert = nil; criticalAlerted = false
            }
            return false
        }
        if let previous = previous, date.timeIntervalSince(previous) > max(25, interval * 2.5) || date < previous {
            resetContinuity()
        }
        previous = date
        if started == nil { started = date }
        count += 1
        let critical = (power?.soc ?? 100) <= 10
        let delay: Double = critical ? 0 : (power?.soc ?? 100) <= 20 ? 10 : 30
        guard count >= 2, date.timeIntervalSince(started!) >= delay else { return false }
        confirmed = true
        let escalated = critical && !criticalAlerted
        guard lastAlert == nil || date.timeIntervalSince(lastAlert!) >= 600 || escalated else { return false }
        lastAlert = date; criticalAlerted = critical
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let defaults: UserDefaults
    let agentOverride: URL?
    init(defaults: UserDefaults = .standard, agentURL: URL? = nil) {
        self.defaults = defaults; self.agentOverride = agentURL; super.init()
    }
    var energyCheckController: EnergyCheckController?
    let worker = DispatchQueue(label: "local.powermon.collect", qos: .utility)
    var timer: Timer?; var busy = false; var sleeping = false; var generation = 0
    var samples: [Sample] = []; var lastPower: Power?; var lastSuccess: Date?
    var drainMonitor = ExternalDrainMonitor()
    var notificationDeliveryEnabled = false
    var notificationStatus = "通知权限：检查中"
    var drainAlerts: Bool { defaults.object(forKey: "externalDrainAlerts") as? Bool ?? true }
    var maxCharge = 0.0; var maxDischarge = 0.0
    var rows: [String: NSMenuItem] = [:]
    var summaryLabels: [String: NSTextField] = [:]
    let summaryView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 194))
    let chargeBar = NSProgressIndicator(frame: NSRect(x: 16, y: 103, width: 288, height: 8))
    var intervalItems: [NSMenuItem] = []; var iconItems: [NSMenuItem] = []; var presetItems: [NSMenuItem] = []
    var interval: Double { let n = defaults.double(forKey: "refreshInterval"); return [2.0, 5.0, 10.0].contains(n) ? n : 2 }
    var showPercentage: Bool { defaults.bool(forKey: "showPercentage") }
    var showPower: Bool { defaults.object(forKey: "showPower") as? Bool ?? true }
    var emojiIcon: Bool { defaults.object(forKey: "iconStyle") == nil || defaults.integer(forKey: "iconStyle") == 1 }
    var statusPreferences: StatusPreferences { StatusPreferences.load(defaults) }
    let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    var agentURL: URL { agentOverride ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/org.powermood.PowerMood.login.plist") }
    var autostartOn: Bool {
        guard let data = try? Data(contentsOf: agentURL),
              let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = p["ProgramArguments"] as? [String], args.first == Bundle.main.executableURL?.path else { return false }
        return p["RunAtLoad"] as? Bool == true
    }
    func setAutostart(_ on: Bool) throws {
        if on {
            guard let exe = Bundle.main.executableURL, FileManager.default.isExecutableFile(atPath: exe.path) else {
                throw NSError(domain: "PowerMon", code: 1, userInfo: [NSLocalizedDescriptionKey: "应用可执行文件不存在"])
            }
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let p: [String: Any] = ["Label": "org.powermood.PowerMood.login", "ProgramArguments": [exe.path], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua"]
            let data = try PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            guard autostartOn else { throw NSError(domain: "PowerMon", code: 2, userInfo: [NSLocalizedDescriptionKey: "自启动配置验证失败"]) }
        } else if FileManager.default.fileExists(atPath: agentURL.path) { try FileManager.default.removeItem(at: agentURL) }
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.title = "⚡ …"
        migrateDisplayPreferences()
        buildMenu()
        notificationDeliveryEnabled = true
        UNUserNotificationCenter.current().delegate = self
        refreshNotificationPermission(request: drainAlerts)
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleepNow), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wakeNow), name: NSWorkspace.didWakeNotification, object: nil)
        startTimer(); tick()
    }
    func migrateDisplayPreferences() {
        guard !defaults.bool(forKey: "compactLayoutV23") else { return }
        defaults.set(true, forKey: "showPower")
        defaults.set(true, forKey: "showPercentage")
        defaults.set(true, forKey: "statusStyleV15")
        defaults.set(true, forKey: "compactLayoutV23")
    }
    func buildMenu() {
        menu.autoenablesItems = false; menu.delegate = self
        func add(_ key: String, _ text: String) {
            let row = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            row.isEnabled = false; rows[key] = row; menu.addItem(row)
        }
        add("header", "PowerMood")
        buildSummary()
        let summary = NSMenuItem(); summary.view = summaryView; menu.addItem(summary)
        menu.addItem(.separator())
        let details = NSMenuItem(title: "详细信息", action: nil, keyEquivalent: "")
        let detailMenu = NSMenu(); detailMenu.autoenablesItems = false
        func detailRows(_ keys: [String], in target: NSMenu) {
            for key in keys {
                let row = NSMenuItem(title: "—", action: nil, keyEquivalent: "")
                row.isEnabled = false; rows[key] = row; target.addItem(row)
            }
        }
        func heading(_ title: String) {
            let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            row.isEnabled = false; detailMenu.addItem(row)
        }
        heading("电源")
        detailRows(["ac", "tele"], in: detailMenu)
        detailMenu.addItem(.separator()); heading("电池")
        detailRows(["detail", "health", "temperature", "cycles", "capacity", "updated"], in: detailMenu)
        let technical = NSMenuItem(title: "技术参数", action: nil, keyEquivalent: "")
        let technicalMenu = NSMenu(); technicalMenu.autoenablesItems = false
        detailRows(["voltage", "current", "adapterVoltage", "adapterCurrent", "pdo"], in: technicalMenu)
        technical.submenu = technicalMenu; detailMenu.addItem(technical)
        details.submenu = detailMenu; menu.addItem(details)
        let history = NSMenuItem(title: "电池充放电趋势", action: nil, keyEquivalent: "")
        let historyMenu = NSMenu(); historyMenu.autoenablesItems = false
        for key in ["trend", "charge", "discharge"] {
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: ""); row.isEnabled = false
            rows[key] = row; historyMenu.addItem(row)
        }
        history.submenu = historyMenu; menu.addItem(history)
        menu.addItem(action("耗电应用检查…", #selector(showEnergyCheck)))
        let settings = NSMenuItem(title: "设置", action: nil, keyEquivalent: "")
        let sub = NSMenu(); sub.autoenablesItems = false
        func group(_ title: String) -> NSMenu {
            let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let child = NSMenu(); child.autoenablesItems = false
            row.submenu = child; sub.addItem(row); return child
        }
        let display = group("菜单栏显示")
        let appearance = group("状态外观")
        let alerts = group("提醒")
        let advanced = group("高级")
        let refresh = NSMenuItem(title: "刷新间隔", action: nil, keyEquivalent: "")
        let refreshMenu = NSMenu(); refreshMenu.autoenablesItems = false
        for seconds in [2, 5, 10] {
            let row = action("\(seconds) 秒", #selector(changeInterval(_:))); row.tag = seconds
            refreshMenu.addItem(row); intervalItems.append(row)
        }
        refresh.submenu = refreshMenu; advanced.addItem(refresh)
        let percentage = action("菜单栏显示电量百分比", #selector(togglePercentage))
        rows["percentage"] = percentage; display.addItem(percentage)
        let power = action("显示电池充放电功率", #selector(togglePower))
        rows["powerDisplay"] = power; display.addItem(power)
        let iconStyle = NSMenuItem(title: "状态样式", action: nil, keyEquivalent: "")
        let iconMenu = NSMenu(); iconMenu.autoenablesItems = false
        for (i, title) in ["颜色圆点 + 电源状态", "状态 Emoji"].enumerated() {
            let row = action(title, #selector(changeIcon(_:))); row.tag = i
            iconMenu.addItem(row); iconItems.append(row)
        }
        iconStyle.submenu = iconMenu; appearance.addItem(iconStyle)
        let presets = NSMenuItem(title: "电量标记预设", action: nil, keyEquivalent: "")
        let presetsMenu = NSMenu(); presetsMenu.autoenablesItems = false
        for (i, name) in StatusPresets.names.enumerated() {
            let row = action(name, #selector(applyPreset(_:))); row.tag = i
            presetsMenu.addItem(row); presetItems.append(row)
        }
        presets.submenu = presetsMenu; appearance.addItem(presets)
        appearance.addItem(action("自定义电量阈值与 Emoji / 文字…", #selector(customizeStatus)))
        let drain = action("接电却掉电时提醒", #selector(toggleDrainAlerts))
        rows["drainAlerts"] = drain; alerts.addItem(drain)
        let permission = action("通知权限…", #selector(notificationPermission))
        rows["notificationPermission"] = permission; alerts.addItem(permission)
        advanced.addItem(action("发送测试提醒", #selector(testDrainNotification)))
        let explanation = NSMenuItem(title: "持续 30 秒；≤20% 时 10 秒；≤10% 连续两次", action: nil, keyEquivalent: "")
        explanation.isEnabled = false; alerts.addItem(explanation)
        let auto = action("登录时启动（下次登录生效）", #selector(toggleAutostart(_:)))
        rows["auto"] = auto; advanced.addItem(auto)
        advanced.addItem(action("清空功率记录", #selector(clearHistory)))
        settings.submenu = sub; menu.addItem(settings)
        menu.addItem(.separator())
        advanced.addItem(action("立即刷新", #selector(AppDelegate.refresh), "r"))
        advanced.addItem(action("关于 PowerMood", #selector(about)))
        menu.addItem(action("退出 PowerMood", #selector(quit), "q"))
        item.menu = menu; syncSettings()
    }
    func buildSummary() {
        func label(_ key: String, _ rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) {
            let field = NSTextField(labelWithString: "—")
            field.frame = rect; field.font = NSFont.systemFont(ofSize: size, weight: weight)
            field.textColor = secondary ? .secondaryLabelColor : .labelColor
            field.lineBreakMode = .byTruncatingTail
            summaryView.addSubview(field); summaryLabels[key] = field
        }
        label("soc", NSRect(x: 16, y: 150, width: 122, height: 36), size: 30, weight: .semibold)
        label("state", NSRect(x: 144, y: 162, width: 160, height: 20), size: 12, weight: .medium)
        chargeBar.isIndeterminate = false; chargeBar.minValue = 0; chargeBar.maxValue = 100; chargeBar.style = .bar
        chargeBar.frame.origin.y = 134; summaryView.addSubview(chargeBar)
        label("powerLabel", NSRect(x: 16, y: 98, width: 110, height: 22), size: 13, secondary: true)
        label("power", NSRect(x: 132, y: 91, width: 172, height: 36), size: 28, weight: .medium)
        label("eta", NSRect(x: 16, y: 65, width: 288, height: 20), size: 12, secondary: true)
        label("input", NSRect(x: 16, y: 36, width: 288, height: 18), size: 11, secondary: true)
        label("adapter", NSRect(x: 16, y: 14, width: 288, height: 18), size: 11, secondary: true)
        summaryLabels["adapter"]?.toolTip = "当前电源向 Mac 报告的功率能力，不代表实时输出。"
        summaryLabels["input"]?.toolTip = "实际输入是整机输入；系统用电来自系统负载遥测。两者差值不严格等于电池充入功率。"
        summaryLabels["power"]?.toolTip = "电池电压 × 瞬时电流，表示电池实测充入或放出功率。"
    }
    func updateSummary(_ power: Power?, date: Date) {
        summaryLabels["soc"]?.stringValue = power?.soc.map { "\($0)%" } ?? "—%"
        chargeBar.doubleValue = Double(power?.soc ?? 0)
        let draining = ExternalDrainMonitor.draining(power)
        let states: [BatteryState: String] = [.charging: "充电中", .full: "已充满", .plugged: "接电 · 未充电", .discharging: "使用电池", .unknown: "状态未知"]
        summaryLabels["state"]?.stringValue = draining ? "接电但正在掉电" : power.flatMap { states[$0.state] } ?? "数据暂不可用"
        summaryLabels["state"]?.textColor = draining ? .systemOrange : .labelColor
        let watts = power?.watts
        summaryLabels["powerLabel"]?.stringValue = watts.map { $0 < -0.05 ? "电池放出" : $0 > 0.05 ? "电池充入" : "电池功率" } ?? "电池功率"
        summaryLabels["power"]?.stringValue = batteryWatts(watts.map(abs), unit: " W")
        let eta = power.map { estimate($0, samples, now: date) } ?? "预计时间：暂不可用"
        summaryLabels["eta"]?.stringValue = eta.replacingOccurrences(of: "（近一分钟平均电流估算）", with: " · 估算").replacingOccurrences(of: "预计时间：采集中 / 当前状态不适合估算", with: power?.state == .full ? "已充满" : "预计时间：采集中").replacingOccurrences(of: "预计时间：当前电流过低或未充放电", with: "预计时间：暂无估算")
        summaryLabels["input"]?.isHidden = power == nil
        summaryLabels["input"]?.stringValue = power == nil ? "" : power?.external == true ? "实际输入 \(fmt(power?.input))W · 系统用电 \(fmt(power?.load))W" : "系统用电 \(fmt(power?.load))W"
        summaryLabels["adapter"]?.isHidden = power?.external != true
        summaryLabels["adapter"]?.stringValue = power?.external == true ? "电源能力 \(integer(power?.adapter?.watts))W" : ""
    }
    func action(_ title: String, _ selector: Selector, _ key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: selector, keyEquivalent: key); row.target = self; return row
    }
    func set(_ key: String, _ text: String, _ color: NSColor = .labelColor) {
        rows[key]?.attributedTitle = NSAttributedString(string: text, attributes: [.font: mono, .foregroundColor: color])
    }
    func syncSettings() {
        intervalItems.forEach { $0.state = Double($0.tag) == interval ? .on : .off }
        rows["percentage"]?.state = showPercentage ? .on : .off
        rows["powerDisplay"]?.state = showPower ? .on : .off
        rows["drainAlerts"]?.state = drainAlerts ? .on : .off
        rows["notificationPermission"]?.title = notificationStatus + "…"
        iconItems.forEach { $0.state = ($0.tag == 1) == emojiIcon ? .on : .off }
        let settings = statusPreferences
        let current = [settings.lowText, settings.middleText, settings.highText]
        presetItems.forEach { $0.state = StatusPresets.levels[$0.tag] == current ? .on : .off }
        rows["auto"]?.state = autostartOn ? .on : .off
    }
    func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    @objc func sleepNow() { sleeping = true; drainMonitor.resetContinuity(); generation += 1; timer?.invalidate() }
    @objc func wakeNow() { sleeping = false; drainMonitor.resetContinuity(); generation += 1; samples.removeAll(); startTimer(); tick() }
    @objc func refresh() { tick() }
    func tick() {
        guard !busy && !sleeping else { return }
        busy = true; let version = generation
        worker.async { [weak self] in
            let power = readPower(); let date = Date()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                guard version == self.generation && !self.sleeping else { if !self.sleeping { self.tick() }; return }
                self.accept(power, date: date); self.syncSettings()
            }
        }
    }
    func accept(_ power: Power?, date: Date) {
        lastPower = power
        if drainAlerts {
            if drainMonitor.update(power, at: date, interval: interval), notificationDeliveryEnabled, let power = power {
                sendDrainNotification(power)
            }
        } else { drainMonitor = ExternalDrainMonitor() }
        if let p = power {
            lastSuccess = date
            if let previous = samples.last, previous.state != p.state { samples.removeAll() }
            samples.append(Sample(date: date, watts: p.watts, current: p.current, state: p.state))
            samples.removeAll { date.timeIntervalSince($0.date) > 300 }
            if samples.count > 150 { samples.removeFirst(samples.count - 150) }
            if let w = p.watts { maxCharge = max(maxCharge, w); maxDischarge = max(maxDischarge, -w) }
        } else { samples.removeAll() }
        render(date)
    }
    func render(_ date: Date = Date()) {
        updateSummary(lastPower, date: date)
        item.button?.image = emojiIcon ? nil : statusIcon(lastPower, settings: statusPreferences)
        item.button?.imagePosition = .imageLeading
        item.button?.title = statusTitle(lastPower, settings: statusPreferences, emoji: emojiIcon,
                                        showPower: showPower, showPercentage: showPercentage,
                                        warning: drainAlerts && drainMonitor.confirmed)
        set("header", "PowerMood", .secondaryLabelColor)
        guard let p = lastPower else {
            item.button?.toolTip = "PowerMood：电池数据暂不可用"
            for key in ["ac", "pdo", "tele", "detail", "health", "temperature", "cycles", "capacity", "updated", "voltage", "current", "adapterVoltage", "adapterCurrent", "trend", "charge", "discharge"] { set(key, "暂不可用", .secondaryLabelColor) }
            return
        }
        let watts = batteryWatts(p.watts)
        item.button?.toolTip = "电池实测功率 \(watts) · 正值充入，负值放出；不代表充电器实际输入"
        if drainAlerts && ExternalDrainMonitor.draining(p) {
            set("header", "⚠️ 接电但正在掉电", .systemOrange)
        }
        if p.external == true {
            set("ac", "电源报告能力：\(integer(p.adapter?.watts)) W")
            set("tele", "系统负载：\(fmt(p.load)) W")
            set("adapterVoltage", "电源档位电压：\(fmt(p.adapter?.voltage.map { Double($0) / 1000 })) V")
            set("adapterCurrent", "电源档位电流：\(fmt(p.adapter?.current.map { Double($0) / 1000 })) A")
            let pdos = p.adapter?.pdo.map { "\(fmt(Double($0.voltage) / 1000))V / \(fmt(Double($0.current) / 1000))A" }.joined(separator: "；") ?? ""
            set("pdo", "支持档位：" + (pdos.isEmpty ? "未知" : pdos))
        } else {
            for key in ["ac", "adapterVoltage", "adapterCurrent", "pdo"] { set(key, p.external == false ? "未接通电源" : "电源状态未知", .secondaryLabelColor) }
            set("tele", "系统负载：\(fmt(p.load)) W")
        }
        set("detail", "电池实测功率：" + watts)
        set("health", "健康度：\(fmt(p.health))%")
        set("temperature", "温度：\(fmt(p.temperature)) °C")
        set("cycles", "循环：\(integer(p.cycles)) 次")
        set("capacity", "满充 / 设计容量：\(integer(p.full)) / \(integer(p.design)) mAh")
        set("updated", "更新于：" + (lastSuccess.map { timeFmt.string(from: $0) } ?? "未知"), .secondaryLabelColor)
        set("voltage", "电池电压：\(fmt(p.voltage.map { Double($0) / 1000 }, "%.2f")) V")
        set("current", "电池电流：\(integer(p.current)) mA")
        let seconds = Int(date.timeIntervalSince(samples.first?.date ?? date))
        set("trend", "📈 最近 \(seconds)秒 · 本次峰值充 \(fmt(maxCharge))W / 放 \(fmt(maxDischarge))W", .secondaryLabelColor)
        set("charge", "  充 + " + spark(samples.map(\.watts), charging: true), .systemGreen)
        set("discharge", "  放 − " + spark(samples.map(\.watts), charging: false), .systemOrange)
    }
    func menuWillOpen(_ menu: NSMenu) {
        if notificationDeliveryEnabled { refreshNotificationPermission(request: false) }
    }
    func refreshNotificationPermission(request: Bool) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            if request && settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    DispatchQueue.main.async {
                        if granted { self?.drainMonitor = ExternalDrainMonitor() }
                        self?.refreshNotificationPermission(request: false)
                    }
                }
                return
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    self.notificationStatus = settings.alertSetting == .enabled ? "系统通知：已允许" : "通知横幅未开启"
                case .denied: self.notificationStatus = "系统通知未允许（点击设置）"
                default: self.notificationStatus = "允许系统通知"
                }
                self.syncSettings()
            }
        }
    }
    @objc func toggleDrainAlerts() {
        defaults.set(!drainAlerts, forKey: "externalDrainAlerts")
        drainMonitor = ExternalDrainMonitor()
        if drainAlerts && notificationDeliveryEnabled { refreshNotificationPermission(request: true) }
        syncSettings(); render(); tick()
    }
    @objc func notificationPermission() {
        refreshNotificationPermission(request: true)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus != .notDetermined {
                DispatchQueue.main.async {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications?id=org.powermood.PowerMood") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
    func sendDrainNotification(_ power: Power?, test: Bool = false) {
        guard notificationDeliveryEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = test ? "PowerMood · 测试提醒" : "⚠️ 接着电源，电池却在掉电"
        content.body = test ? "提醒已正常发送。接电后持续放电时，会在这里提醒你。" :
            "剩余电量 \(power?.soc.map { "\($0)%" } ?? "未知")，电池功率 \(fmt(power?.watts)) W。请检查充电器、线缆，或降低负载。"
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                if test && settings.authorizationStatus == .notDetermined {
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        DispatchQueue.main.async {
                            self?.refreshNotificationPermission(request: false)
                            if granted { self?.sendDrainNotification(nil, test: true) }
                        }
                    }
                } else {
                    DispatchQueue.main.async { self?.refreshNotificationPermission(request: false) }
                }
                return
            }
            center.add(UNNotificationRequest(identifier: test ? "drain-test" : "external-drain", content: content, trigger: nil)) { error in
                if let error = error {
                    DispatchQueue.main.async {
                        self?.notificationStatus = "通知发送失败：" + error.localizedDescription
                        self?.syncSettings()
                    }
                }
            }
        }
    }
    @objc func testDrainNotification() { sendDrainNotification(nil, test: true) }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.item.button?.performClick(nil) }
        completionHandler()
    }
    @objc func showEnergyCheck() {
        if energyCheckController == nil { energyCheckController = EnergyCheckController() }
        energyCheckController?.present()
    }
    @objc func changeInterval(_ sender: NSMenuItem) { defaults.set(sender.tag, forKey: "refreshInterval"); startTimer(); syncSettings(); tick() }
    @objc func togglePercentage() { defaults.set(!showPercentage, forKey: "showPercentage"); syncSettings(); render() }
    @objc func togglePower() { defaults.set(!showPower, forKey: "showPower"); syncSettings(); render() }
    @objc func changeIcon(_ sender: NSMenuItem) { defaults.set(sender.tag, forKey: "iconStyle"); syncSettings(); render() }
    @objc func applyPreset(_ sender: NSMenuItem) {
        guard StatusPresets.levels.indices.contains(sender.tag) else { return }
        var settings = statusPreferences
        let levels = StatusPresets.levels[sender.tag]
        settings.lowText = levels[0]; settings.middleText = levels[1]; settings.highText = levels[2]
        do {
            try settings.save(defaults); defaults.set(1, forKey: "iconStyle")
            syncSettings(); render()
        } catch {
            let alert = NSAlert(); alert.messageText = "无法保存预设"; alert.informativeText = error.localizedDescription; alert.runModal()
        }
    }
    @objc func customizeStatus() {
        let alert = NSAlert()
        defer { alert.window.orderOut(nil) }
        alert.messageText = "自定义菜单栏状态"
        alert.informativeText = "低电量：≤下限；高电量：≥上限；中间为中电量。\n可选择 Emoji，或直接输入短文字。每项最多 8 个字符。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "恢复默认")
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 370))
        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat) {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: y, width: width, height: 22); view.addSubview(field)
        }
        label("低电量 ≤（%）", x: 0, y: 340, width: 135)
        let low = NSTextField(frame: NSRect(x: 140, y: 340, width: 60, height: 24)); view.addSubview(low)
        label("高电量 ≥（%）", x: 215, y: 340, width: 135)
        let high = NSTextField(frame: NSRect(x: 355, y: 340, width: 60, height: 24)); view.addSubview(high)
        var boxes: [NSComboBox] = []
        let captions = ["低电量标记", "中电量标记", "高电量标记", "充电中前缀", "接电未充电前缀", "已充满前缀", "数据未知标记"]
        for (i, caption) in captions.enumerated() {
            let y = CGFloat(300 - i * 36)
            label(caption, x: 0, y: y, width: 170)
            let box = NSComboBox(frame: NSRect(x: 180, y: y, width: 240, height: 26))
            box.isEditable = true; box.completes = false; box.addItems(withObjectValues: StatusPresets.choices[i])
            view.addSubview(box); boxes.append(box)
        }
        label("充电状态前缀可留空。百分比、功率在菜单中独立开关。", x: 0, y: 42, width: 450)
        let errorLabel = NSTextField(labelWithString: "")
        errorLabel.textColor = .systemRed; errorLabel.frame = NSRect(x: 0, y: 8, width: 450, height: 26); view.addSubview(errorLabel)
        func fill(_ settings: StatusPreferences) {
            low.stringValue = String(settings.low); high.stringValue = String(settings.high)
            let texts = [settings.lowText, settings.middleText, settings.highText, settings.charging, settings.plugged, settings.full, settings.unknown]
            for (box, text) in zip(boxes, texts) { box.stringValue = text }
        }
        fill(statusPreferences); alert.accessoryView = view
        NSApp.activate(ignoringOtherApps: true)
        while true {
            let response = alert.runModal()
            if response == .alertSecondButtonReturn { return }
            if response == .alertThirdButtonReturn { fill(StatusPreferences()); errorLabel.stringValue = "已填入默认设置，点击保存生效。"; continue }
            alert.window.makeFirstResponder(nil)
            guard let lowValue = Int(low.stringValue.trimmingCharacters(in: .whitespaces)),
                  let highValue = Int(high.stringValue.trimmingCharacters(in: .whitespaces)),
                  (0...99).contains(lowValue), (1...100).contains(highValue), lowValue < highValue else {
                errorLabel.stringValue = "请输入 0–100 的整数，下限必须小于上限。"; continue
            }
            let texts = boxes.map { $0.stringValue.trimmingCharacters(in: .whitespaces) }
            var settings = StatusPreferences()
            settings.low = lowValue; settings.high = highValue
            settings.lowText = texts[0]; settings.middleText = texts[1]; settings.highText = texts[2]
            settings.charging = texts[3]; settings.plugged = texts[4]; settings.full = texts[5]; settings.unknown = texts[6]
            guard settings.valid else { errorLabel.stringValue = "电量标记不能为空；每项最多 8 字符，不能换行。"; continue }
            do {
                try settings.save(defaults)
                // 输入的 Emoji 或文字保存后立即用于菜单栏。
                defaults.set(1, forKey: "iconStyle")
                syncSettings(); render(); return
            } catch { errorLabel.stringValue = "保存失败：" + error.localizedDescription }
        }
    }

    @objc func clearHistory() { samples.removeAll(); maxCharge = 0; maxDischarge = 0; render() }
    @objc func toggleAutostart(_ sender: NSMenuItem) {
        do { try setAutostart(!autostartOn); syncSettings() }
        catch { let alert = NSAlert(); alert.messageText = "无法更新自启动设置"; alert.informativeText = error.localizedDescription; alert.runModal(); syncSettings() }
    }
    @objc func about() {
        let alert = NSAlert(); alert.messageText = "PowerMood 2.3.1"
        alert.informativeText = "电池与电源监控\n\n协商功率是电源档位的能力，实际输入来自系统遥测。电池功率正值为充电、负值为放电。\n健康度 = 满充容量 ÷ 设计容量，优先使用 NominalChargeCapacity。\n时间按近期平均电流估算，会受负载、温度和充电末段影响。"
        alert.runModal()
    }
    @objc func quit() { timer?.invalidate(); NSStatusBar.system.removeStatusItem(item); NSApp.terminate(nil) }
}

func selfTest() {
    func check(_ condition: @autoclosure () -> Bool, _ name: String) { guard condition() else { fatalError("FAIL: \(name)") }; print("PASS: \(name)") }
    let unsigned = NSNumber(value: UInt64.max - 999)
    check(number(unsigned) == -1000, "UInt64 负电流")
    var fixture: [String: Any] = ["BatteryInstalled": true, "Voltage": 12000, "InstantAmperage": unsigned, "CurrentCapacity": 50, "NominalChargeCapacity": 4000, "DesignCapacity": 5000, "AppleRawCurrentCapacity": 2000, "ExternalConnected": false, "BatteryData": ["Voltage": 1, "CurrentCapacity": 1]]
    let p = parsePower(fixture)!
    check(p.watts == -12 && p.soc == 50 && p.health == 80, "放电功率与顶层字段、健康度")
    check(p.temperature == nil && p.cycles == nil && p.adapter == nil, "缺失字段保持未知")
    let now = Date(); let history = (0..<4).map { Sample(date: now.addingTimeInterval(Double(-$0 * 5)), watts: -12, current: -1000, state: .discharging) }
    check(estimate(p, history, now: now).contains("2小时0分钟"), "平均电流续航估算")
    check(parsePower([:]) == nil, "无电池")
    fixture["ExternalConnected"] = true; fixture["IsCharging"] = true
    check(parsePower(fixture)?.state == .charging, "充电状态")
    fixture["FullyCharged"] = true
    check(parsePower(fixture)?.state == .full, "满电状态")
    fixture["FullyCharged"] = false; fixture["IsCharging"] = false
    check(parsePower(fixture)?.state == .plugged, "接电未充电")
    fixture["AdapterDetails"] = ["Watts": 40, "UsbHvcMenu": [["MaxVoltage": 20000, "Index": 3, "MaxCurrent": 2000]]]
    check(parsePower(fixture)?.adapter?.pdo.first?.voltage == 20000, "PDO 不依赖字段顺序")
    fixture.removeValue(forKey: "AdapterDetails")
    fixture["BestAdapterIndex"] = 1; fixture["AppleRawAdapterDetails"] = [["Watts": 20], ["Watts": 40]]
    check(parsePower(fixture)?.adapter?.watts == 40, "多个适配器")
    func drainPower(_ soc: Int = 50, _ amps: Int = -1000, _ connected: Bool = true) -> Power {
        var row = fixture
        row["CurrentCapacity"] = soc; row["InstantAmperage"] = NSNumber(value: amps)
        row["ExternalConnected"] = connected
        return parsePower(row)!
    }
    var monitor = ExternalDrainMonitor()
    func drain(_ seconds: Double, _ soc: Int = 50, _ amps: Int = -1000, _ connected: Bool = true) -> Bool {
        monitor.update(drainPower(soc, amps, connected), at: now.addingTimeInterval(seconds), interval: 10)
    }
    check(!drain(0) && !drain(10) && !drain(20) && drain(30), "接电负功率持续 30 秒提醒")
    check(monitor.confirmed && !drain(40), "持续异常显示警示且不重复通知")
    check(drain(50, 7), "已提醒后跌至 10% 再次警告")
    check(!drain(60, 7) && !drain(640, 7), "危急提醒去重、采样中断重新计时")
    check(drain(650, 7), "持续异常十分钟后可再次提醒")
    check(!drain(660, 7, 0) && !monitor.confirmed, "零功率不报警并清除警示")
    check(!drain(670, 7) && drain(680, 7), "7% 时连续两次采样立即提醒")
    monitor = ExternalDrainMonitor()
    check(!drain(0, 20) && drain(10, 20), "20% 时十秒提醒")
    monitor = ExternalDrainMonitor()
    check(!drain(0, 50, -1) && !drain(30, 50, -1), "忽略不足 0.1W 的零点噪声")
    check(!drain(40, 7, -1000, false) && !drain(50, 7, -1000, false), "拔电源正常放电不提醒")
    monitor = ExternalDrainMonitor()
    check(!drain(0) && !drain(10), "正常等待防抖")
    _ = monitor.update(nil, at: now.addingTimeInterval(20), interval: 10)
    check(!drain(30) && !drain(40) && !drain(50) && drain(60), "读取失败后重新计算连续时间")
    monitor.resetContinuity()
    check(!monitor.confirmed && !drain(70), "休眠或恢复时不沿用连续时长")
    monitor = ExternalDrainMonitor()
    check(!drain(30) && !drain(20) && !drain(30), "系统时间倒退重置持续时长")
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let suite = "local.powermon.tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("powermon-tests-" + UUID().uuidString)
    defer { prefs.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
    let d = AppDelegate(defaults: prefs, agentURL: temp.appendingPathComponent("agent.plist")); d.buildMenu()
    do {
        try d.setAutostart(true); check(d.autostartOn, "自启动配置写入并校验")
        try d.setAutostart(false); check(!d.autostartOn, "自启动配置关闭")
    } catch { fatalError("自启动测试失败: \(error)") }
    prefs.set(5, forKey: "refreshInterval"); prefs.set(true, forKey: "showPercentage")
    let restored = AppDelegate(defaults: prefs, agentURL: temp.appendingPathComponent("agent.plist"))
    check(restored.interval == 5 && restored.showPercentage, "设置持久化")
    NSStatusBar.system.removeStatusItem(restored.item)
    check(d.item.menu === d.menu, "菜单已绑定")
    var custom = StatusPreferences()
    check(custom.level(79) == "🟡" && custom.level(80) == "🟢" && custom.level(20) == "🔴", "默认阈值边界：80% 起绿色")
    custom.low = 30; custom.high = 90; custom.lowText = "低"; custom.middleText = "🟠"; custom.highText = "充足"
    check(custom.level(30) == "低" && custom.level(89) == "🟠" && custom.level(90) == "充足", "自定义阈值与文字、Emoji")
    do { try custom.save(prefs) } catch { fatalError("保存失败") }
    check(StatusPreferences.load(prefs).high == 90 && StatusPreferences.load(prefs).highText == "充足", "自定义配置持久化")
    custom.low = 90; check(!custom.valid, "拒绝重叠阈值")
    custom.low = 30; custom.highText = "123456789"; check(!custom.valid, "拒绝过长文字")
    custom.highText = "高\n"; check(!custom.valid, "拒绝换行")
    prefs.removeObject(forKey: "customStatus")
    var preserved = StatusPreferences(); preserved.low = 25; preserved.high = 85; preserved.charging = "充"
    do { try preserved.save(prefs) } catch { fatalError("保存失败") }
    for index in [1, 2] {
        let selection = NSMenuItem(); selection.tag = index; d.applyPreset(selection)
        let loaded = StatusPreferences.load(prefs)
        check([loaded.lowText, loaded.middleText, loaded.highText] == StatusPresets.levels[index], "预设保存与生效 \(index)")
        check(loaded.low == 25 && loaded.high == 85 && loaded.charging == "充", "预设保留阈值与状态前缀 \(index)")
    }
    check(!StatusPresets.choices[0].contains("🟢") && !StatusPresets.choices[2].contains("🔴") && !StatusPresets.choices[3].contains("🔋"), "下拉选项按状态隔离")
    prefs.removeObject(forKey: "customStatus")
    let icon = statusIcon(p)
    check(!icon.isTemplate && icon.size.width == 12 && icon.tiffRepresentation != nil, "颜色状态图标渲染")
    prefs.set(false, forKey: "showPercentage"); prefs.set(true, forKey: "showPower")
    d.accept(p, date: now)
    check(d.item.button?.title == "🔋−12.0W🟡" && d.item.button?.image == nil, "放电状态显示实测负功率")
    d.togglePercentage()
    check(d.item.button?.title == "🔋−12.0W🟡50%" && d.rows["percentage"]?.state == .on, "百分比可独立开启")
    d.togglePower()
    check(d.item.button?.title == "🔋🟡50%", "功率可独立关闭")
    d.togglePercentage()
    check(d.item.button?.title == "🔋🟡", "关闭数字保留状态和电量标记")
    prefs.set(0, forKey: "iconStyle"); d.render()
    check(d.item.button?.image != nil && d.item.button?.title == "🔋", "颜色圆点与电源状态")
    var stateFixture = fixture
    stateFixture["CurrentCapacity"] = 75; stateFixture["IsCharging"] = true
    check(statusEmoji(parsePower(stateFixture)) == "⚡🟡", "充电与中电量同时显示")
    stateFixture["IsCharging"] = false; stateFixture["CurrentCapacity"] = 10
    check(statusEmoji(parsePower(stateFixture)) == "🔌🔴", "接电未充与低电量同时显示")
    stateFixture["FullyCharged"] = true
    check(statusEmoji(parsePower(stateFixture)) == "✅🔴", "满电状态与电量档位同时显示")
    check(statusEmoji(nil) == "⚪", "数据不可用状态")
    func title(_ power: Power?, _ powerOn: Bool = true, _ percentageOn: Bool = true, _ emoji: Bool = true, _ settings: StatusPreferences = StatusPreferences()) -> String {
        statusTitle(power, settings: settings, emoji: emoji, showPower: powerOn, showPercentage: percentageOn)
    }
    var chargingFixture = fixture
    chargingFixture["InstantAmperage"] = 1225; chargingFixture["IsCharging"] = true
    chargingFixture["PowerTelemetryData"] = ["SystemPowerIn": 38200, "SystemLoad": 22100]
    let charging = parsePower(chargingFixture)!
    check(title(charging) == "⚡14.7W🟡50%", "状态栏充电功率使用电池实测 14.7W，不用输入 38.2W")
    check(title(p) == "🔋−12.0W🟡50%", "状态栏放电布局")
    check(title(charging, false) == "⚡🟡50%" && title(charging, true, false) == "⚡14.7W🟡", "功率百分比独立开关")
    check(title(charging, true, true, false) == "⚡14.7W50%", "圆点模式不重复电量标记")
    var customTitle = StatusPreferences(); customTitle.middleText = "适中"; customTitle.charging = "充"
    check(title(charging, true, true, true, customTitle) == "充14.7W适中50%", "自定义状态与电量标记按新顺序排列")
    chargingFixture["IsCharging"] = false; chargingFixture["InstantAmperage"] = 0
    check(title(parsePower(chargingFixture)) == "🔌0.0W🟡50%", "接电未充显示零功率")
    chargingFixture["FullyCharged"] = true; chargingFixture["CurrentCapacity"] = 100
    check(title(parsePower(chargingFixture)) == "✅🟢100%", "满电静置时隐藏状态栏功率")
    chargingFixture["InstantAmperage"] = -1
    check(title(parsePower(chargingFixture)) == "✅🟢100%", "满电忽略微小电流噪声")
    chargingFixture["InstantAmperage"] = 100
    check(title(parsePower(chargingFixture)) == "✅1.2W🟢100%", "满电标志下仍有实际充入时保留功率")
    chargingFixture["InstantAmperage"] = -1000
    check(title(parsePower(chargingFixture)) == "🔌−12.0W🟢100%", "接电掉电覆盖满电状态")
    chargingFixture.removeValue(forKey: "InstantAmperage"); chargingFixture.removeValue(forKey: "CurrentCapacity")
    check(title(parsePower(chargingFixture)) == "✅—W⚪—%", "缺失电流电量不假装为零")
    check(batteryWatts(-0.01) == "0.0W" && title(nil) == "—W⚪—%", "消除负零及失败占位")
    prefs.set(false, forKey: "showPower"); prefs.set(false, forKey: "showPercentage")
    d.migrateDisplayPreferences()
    check(d.showPower && d.showPercentage, "升级首次开启功率与百分比")
    prefs.set(false, forKey: "showPower"); d.migrateDisplayPreferences()
    check(!d.showPower, "迁移只执行一次，不覆盖后续设置")
    d.accept(charging, date: now)
    check(d.summaryLabels["input"]?.stringValue.contains("38.2W") == true && d.summaryLabels["power"]?.stringValue == "14.7 W", "面板区分整机输入与电池充入")
    check(d.summaryLabels["input"]?.stringValue == "实际输入 38.2W · 系统用电 22.1W", "主面板并排展示输入与系统用电")
    var differentAdapter = fixture
    differentAdapter["AdapterDetails"] = ["Watts": 20]
    differentAdapter.removeValue(forKey: "PowerTelemetryData")
    d.accept(parsePower(differentAdapter), date: now)
    check(d.summaryLabels["input"]?.stringValue == "实际输入 未知W · 系统用电 未知W" && d.summaryLabels["adapter"]?.stringValue == "电源能力 20W", "更换电源按新报告能力刷新，缺失输入不沿用旧值")
    d.accept(p, date: now)
    check(d.summaryLabels["input"]?.stringValue == "系统用电 未知W" && d.summaryLabels["adapter"]?.isHidden == true && d.summaryLabels["adapter"]?.stringValue == "", "断电保留系统用电，清除输入与电源能力")
    d.accept(p, date: now); d.accept(nil, date: now)
    check(d.rows["detail"]?.attributedTitle?.string == "暂不可用" && d.lastPower == nil, "失败清除旧数据")
    check(d.summaryLabels["input"]?.isHidden == true && d.summaryLabels["power"]?.stringValue == "— W" && d.summaryLabels["state"]?.textColor == .labelColor, "失败清除输入、功率和警示颜色")
    d.busy = true; d.tick(); check(d.busy, "禁止重叠采集")
    d.sleepNow(); check(d.sleeping && d.timer == nil, "休眠停止采集")
    check(d.drainAlerts && !d.notificationDeliveryEnabled, "提醒默认开启，离线测试禁止发送通知")
    d.sleeping = false; d.busy = true
    d.accept(drainPower(7), date: now)
    d.accept(drainPower(7), date: now.addingTimeInterval(5))
    check(d.item.button?.title.contains("⚠️") == true && d.rows["header"]?.attributedTitle?.string.contains("正在掉电") == true,
          "接电负功率覆盖满电标志并显示警示")
    d.toggleDrainAlerts()
    check(!d.drainAlerts && !d.drainMonitor.confirmed && d.rows["drainAlerts"]?.state == .off, "设置关闭提醒并移除警示")
    d.toggleDrainAlerts()
    check(d.drainAlerts, "提醒开关持久化")
    NSStatusBar.system.removeStatusItem(d.item)
    energyCheckSelfTest()
    print("All checks passed")
}
final class PreviewCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath.fill(bounds)
    }
}
func exportPreview(_ view: NSView, to url: URL, appearance: NSAppearance) throws {
    let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = appearance; window.backgroundColor = .windowBackgroundColor
    let canvas = PreviewCanvas(frame: view.bounds)
    canvas.addSubview(view); view.frame.origin = .zero
    window.contentView = canvas
    canvas.appearance = appearance; view.appearance = appearance
    canvas.layoutSubtreeIfNeeded(); canvas.display()
    let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
    canvas.cacheDisplay(in: canvas.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    view.removeFromSuperview(); window.contentView = nil
}
func uiPreviews() throws {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let suite = "local.powermood.preview." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let d = AppDelegate(defaults: prefs); d.buildMenu()
    defer { NSStatusBar.system.removeStatusItem(d.item) }
    let now = Date()
    var fixture: [String: Any] = ["Voltage": 12000, "InstantAmperage": 1225, "CurrentCapacity": 50, "ExternalConnected": true, "IsCharging": true, "NominalChargeCapacity": 4000, "AppleRawCurrentCapacity": 2000, "AdapterDetails": ["Watts": 40], "PowerTelemetryData": ["SystemPowerIn": 38200, "SystemLoad": 22100]]
    for (name, amps, external, soc, full) in [("charging", 1225, true, 50, false), ("discharging", -1025, false, 50, false), ("plugged", 0, true, 50, false), ("draining", -433, true, 50, false), ("full", 0, true, 100, true), ("unavailable", 0, false, 50, false)] {
        fixture["InstantAmperage"] = amps; fixture["ExternalConnected"] = external
        fixture["CurrentCapacity"] = soc; fixture["FullyCharged"] = full; fixture["IsCharging"] = amps > 0
        let power = name == "unavailable" ? nil : parsePower(fixture)
        d.samples.removeAll()
        for offset in [10.0, 5.0, 0.0] { d.accept(power, date: now.addingTimeInterval(-offset)) }
        for (theme, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 352, height: 296))
            let status = NSTextField(labelWithString: statusTitle(power, settings: StatusPreferences(), emoji: true, showPower: true, showPercentage: true, warning: name == "draining"))
            status.frame = NSRect(x: 16, y: 259, width: 320, height: 23); status.font = .systemFont(ofSize: 14, weight: .medium)
            canvas.addSubview(status)
            let title = NSTextField(labelWithString: "PowerMood · 演示数据")
            title.frame = NSRect(x: 16, y: 231, width: 320, height: 18); title.font = .systemFont(ofSize: 11); title.textColor = .secondaryLabelColor
            canvas.addSubview(title)
            d.summaryView.frame.origin = NSPoint(x: 16, y: 28); canvas.addSubview(d.summaryView)
            try exportPreview(canvas, to: directory.appendingPathComponent("\(name)-\(theme).png"), appearance: NSAppearance(named: appearanceName)!)
            d.summaryView.removeFromSuperview()
        }
    }
    let energy = EnergyCheckController()
    energy.preparePreview()
    let energyView = energy.window!.contentView!
    for (theme, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
        try exportPreview(energyView, to: directory.appendingPathComponent("energy-\(theme).png"), appearance: NSAppearance(named: appearanceName)!)
    }
    energy.preparePreview(expanded: true)
    try exportPreview(energyView, to: directory.appendingPathComponent("energy-expanded-light.png"), appearance: NSAppearance(named: .aqua)!)
    energy.close()
    print("预览已导出：" + directory.path)
}
if CommandLine.arguments.contains("--ui-preview") {
    do { try uiPreviews() } catch { fatalError("预览失败: \(error)") }
} else if CommandLine.arguments.contains("--self-test") { selfTest() }
else if CommandLine.arguments.contains("--energy-check") {
    let first = EnergyCheck.snapshot()
    Thread.sleep(forTimeInterval: 3)
    let last = EnergyCheck.snapshot()
    let rows = EnergyCheck.compare(first, last)
    print("可读取 \(last.processes.count)/\(last.total) 个进程，按 CPU 占用排序（非瓦数）")
    for row in rows.prefix(12) {
        print(String(format: "%@ · CPU %.1f%% · 唤醒 %.1f/秒 · 磁盘 %.2f MB/秒 · %d 进程", row.name, row.cpu, row.wakes, row.disk, row.processes))
    }
} else if CommandLine.arguments.contains("--snapshot") {
    if let p = readPower() { print("状态: \(p.state.rawValue), 电量: \(integer(p.soc))%, 电池功率: \(fmt(p.watts))W, 温度: \(fmt(p.temperature))°C, 健康度: \(fmt(p.health))%, 输入: \(fmt(p.input))W, 负载: \(fmt(p.load))W, PD: \(integer(p.adapter?.watts))W") }
    else { print("电池数据暂不可用") }
} else {
    let app = NSApplication.shared
    // 避免从构建目录和安装目录同时启动两份。
    let duplicates = NSRunningApplication.runningApplications(withBundleIdentifier: "org.powermood.PowerMood").filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if duplicates.isEmpty {
        let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
    }
}
