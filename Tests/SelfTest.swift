import AppKit
import UserNotifications

func selfTest() {
    func check(_ condition: @autoclosure () -> Bool, _ name: String) { guard condition() else { fatalError("FAIL: \(name)") }; print("PASS: \(name)") }
    let unsigned = NSNumber(value: UInt64.max - 999)
    check(number(unsigned) == -1000, "UInt64 负电流")
    var fixture: [String: Any] = ["BatteryInstalled": true, "Voltage": 12000, "InstantAmperage": unsigned, "CurrentCapacity": 50, "NominalChargeCapacity": 4000, "DesignCapacity": 5000, "AppleRawCurrentCapacity": 2000, "ExternalConnected": false, "BatteryData": ["Voltage": 1, "CurrentCapacity": 1]]
    let p = parsePower(fixture)!
    check(p.watts == -12 && p.soc == 50 && p.health == 80, "放电功率与顶层字段、健康度")
    check(p.temperature == nil && p.cycles == nil && p.adapter == nil, "缺失字段保持未知")
    let now = Date(); let history = (0..<4).map { Sample(date: now.addingTimeInterval(Double(-$0 * 5)), watts: -12, current: -1000, state: .discharging) }
    check(estimate(p, history, now: now).contains(localized("2小时0分钟", "2h 0m")), "平均电流续航估算")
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
    d.busy = true  // Keep hardware reads out of the menu tests.
    for seconds in [10, 2, 5] {
        let index = AppDelegate.intervals.firstIndex(of: seconds)!
        d.intervalPicker.selectedSegment = index
        d.intervalPicker.sendAction(d.intervalPicker.action!, to: d)
        check(d.timer?.timeInterval == Double(seconds) && prefs.integer(forKey: "refreshInterval") == seconds,
              "切换刷新间隔并保存 \(seconds)")
        check(d.intervalItems.filter { $0.state == .on }.map(\.tag) == [seconds] && d.measuredInterval == nil,
              "菜单勾选和实测值重置")
        d.recordAutomaticSample(100)
        d.accept(nil, date: now)
        d.recordAutomaticSample(100 + Double(seconds) + 0.1)
        check(d.timingLabel.stringValue.contains("\(seconds).1"), "手动采样不影响自动间隔")
    }
    let ten = d.intervalItems.first { $0.tag == 10 }!
    ten.menu!.performActionForItem(at: ten.menu!.index(of: ten))
    check(d.intervalPicker.selectedSegment == 2 && d.timer?.timeInterval == 10, "高级菜单同步到主面板")
    d.setInterval(5)
    d.busy = false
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
    check(d.summaryLabels["input"]?.stringValue == localized("实际输入 38.2W · 系统用电 22.1W", "Input 38.2W · System 22.1W"), "主面板并排展示输入与系统用电")
    var differentAdapter = fixture
    differentAdapter["AdapterDetails"] = ["Watts": 20]
    differentAdapter.removeValue(forKey: "PowerTelemetryData")
    d.accept(parsePower(differentAdapter), date: now)
    check(d.summaryLabels["input"]?.stringValue == localized("实际输入 — · 系统用电 —", "Input — · System —") && d.summaryLabels["adapter"]?.stringValue == localized("电源能力 20W", "Adapter rating 20W"), "更换电源按新报告能力刷新，缺失输入不沿用旧值")
    d.accept(p, date: now)
    check(d.summaryLabels["input"]?.stringValue == localized("系统用电 —", "System —") && d.summaryLabels["adapter"]?.isHidden == true && d.summaryLabels["adapter"]?.stringValue == "", "断电保留系统用电，清除输入与电源能力")
    d.accept(p, date: now); d.accept(nil, date: now)
    check(d.rows["detail"]?.attributedTitle?.string == localized("暂不可用", "Unavailable") && d.lastPower == nil, "失败清除旧数据")
    check(d.summaryLabels["input"]?.isHidden == true && d.summaryLabels["power"]?.stringValue == "— W" && d.summaryLabels["state"]?.textColor == .labelColor, "失败清除输入、功率和警示颜色")
    check(d.chargeBar.isHidden, "缺失电量不显示空进度条")
    check(d.menu.items.contains { $0.keyEquivalent == "r" }, "主菜单提供快捷刷新")
    check(d.menu.items.contains { $0.keyEquivalent == "e" }, "快捷检查应用")
    d.busy = true; d.tick(); check(d.busy, "禁止重叠采集")
    d.sleepNow(); check(d.sleeping && d.timer == nil, "休眠停止采集")
    check(d.drainAlerts && !d.notificationDeliveryEnabled, "提醒默认开启，离线测试禁止发送通知")
    d.sleeping = false; d.busy = true
    d.accept(drainPower(7), date: now)
    d.accept(drainPower(7), date: now.addingTimeInterval(5))
    check(d.item.button?.title.contains("⚠️") == true && d.rows["header"]?.attributedTitle?.string.contains(localized("正在掉电", "Draining")) == true,
          "接电负功率覆盖满电标志并显示警示")
    d.toggleDrainAlerts()
    check(!d.drainAlerts && !d.drainMonitor.confirmed && d.rows["drainAlerts"]?.state == .off, "设置关闭提醒并移除警示")
    d.toggleDrainAlerts()
    check(d.drainAlerts, "提醒开关持久化")
    NSStatusBar.system.removeStatusItem(d.item)
    let peaks: [Double?] = [12, -12] + Array(repeating: nil, count: 148)
    for direction in [true, false] {
        let trend = spark(peaks, charging: direction)
        check(trend.count == 36 && trend.first == "█" && trend.last == "·", "趋势压缩保留峰值及空缺")
    }
    energyCheckSelfTest()
    print("All checks passed")
}
