import AppKit

extension AppDelegate {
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
        let details = NSMenuItem(title: localized("详细信息", "Details"), action: nil, keyEquivalent: "")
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
        heading(localized("电源", "Power source"))
        detailRows(["ac", "tele"], in: detailMenu)
        detailMenu.addItem(.separator()); heading(localized("电池", "Battery"))
        detailRows(["detail", "health", "temperature", "cycles", "capacity", "updated"], in: detailMenu)
        let technical = NSMenuItem(title: localized("技术参数", "Technical details"), action: nil, keyEquivalent: "")
        let technicalMenu = NSMenu(); technicalMenu.autoenablesItems = false
        detailRows(["voltage", "current", "adapterVoltage", "adapterCurrent", "pdo"], in: technicalMenu)
        technical.submenu = technicalMenu; detailMenu.addItem(technical)
        details.submenu = detailMenu; menu.addItem(details)
        let history = NSMenuItem(title: localized("电池充放电趋势", "Battery trends"), action: nil, keyEquivalent: "")
        let historyMenu = NSMenu(); historyMenu.autoenablesItems = false
        for key in ["trend", "charge", "discharge"] {
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: ""); row.isEnabled = false
            rows[key] = row; historyMenu.addItem(row)
        }
        history.submenu = historyMenu; menu.addItem(history)
        menu.addItem(action(localized("耗电应用检查…", "Energy check…"), #selector(showEnergyCheck), "e"))
        let settings = NSMenuItem(title: localized("设置", "Settings"), action: nil, keyEquivalent: "")
        let sub = NSMenu(); sub.autoenablesItems = false
        func group(_ title: String) -> NSMenu {
            let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let child = NSMenu(); child.autoenablesItems = false
            row.submenu = child; sub.addItem(row); return child
        }
        let display = group(localized("菜单栏显示", "Menu bar"))
        let appearance = group(localized("状态外观", "Appearance"))
        let alerts = group(localized("提醒", "Alerts"))
        let advanced = group(localized("高级", "Advanced"))
        let refresh = NSMenuItem(title: localized("刷新间隔", "Refresh interval"), action: nil, keyEquivalent: "")
        let refreshMenu = NSMenu(); refreshMenu.autoenablesItems = false
        for seconds in Self.intervals {
            let row = action(localized("\(seconds) 秒", "\(seconds) seconds"), #selector(changeInterval(_:))); row.tag = seconds
            refreshMenu.addItem(row); intervalItems.append(row)
        }
        refresh.submenu = refreshMenu; advanced.addItem(refresh)
        let percentage = action(localized("菜单栏显示电量百分比", "Show battery percentage"), #selector(togglePercentage))
        rows["percentage"] = percentage; display.addItem(percentage)
        let power = action(localized("显示电池充放电功率", "Show battery power"), #selector(togglePower))
        rows["powerDisplay"] = power; display.addItem(power)
        let iconStyle = NSMenuItem(title: localized("状态样式", "Status style"), action: nil, keyEquivalent: "")
        let iconMenu = NSMenu(); iconMenu.autoenablesItems = false
        for (i, title) in [localized("颜色圆点 + 电源状态", "Color dot + power state"), localized("状态 Emoji", "Status emoji")].enumerated() {
            let row = action(title, #selector(changeIcon(_:))); row.tag = i
            iconMenu.addItem(row); iconItems.append(row)
        }
        iconStyle.submenu = iconMenu; appearance.addItem(iconStyle)
        let presets = NSMenuItem(title: localized("电量标记预设", "Battery presets"), action: nil, keyEquivalent: "")
        let presetsMenu = NSMenu(); presetsMenu.autoenablesItems = false
        for (i, name) in StatusPresets.names.enumerated() {
            let row = action(name, #selector(applyPreset(_:))); row.tag = i
            presetsMenu.addItem(row); presetItems.append(row)
        }
        presets.submenu = presetsMenu; appearance.addItem(presets)
        appearance.addItem(action(localized("自定义电量阈值与 Emoji / 文字…", "Customize levels and labels…"), #selector(customizeStatus)))
        let drain = action(localized("接电却掉电时提醒", "Alert when draining on power"), #selector(toggleDrainAlerts))
        rows["drainAlerts"] = drain; alerts.addItem(drain)
        let permission = action(localized("通知权限…", "Notification access…"), #selector(notificationPermission))
        rows["notificationPermission"] = permission; alerts.addItem(permission)
        alerts.addItem(action(localized("发送测试提醒", "Send test alert"), #selector(testDrainNotification)))
        let explanation = NSMenuItem(title: localized("持续 30 秒；≤20% 时 10 秒；≤10% 连续两次", "30s normally · 10s at ≤20% · Two readings at ≤10%"), action: nil, keyEquivalent: "")
        explanation.isEnabled = false; alerts.addItem(explanation)
        let auto = action(localized("登录时启动（下次登录生效）", "Launch at login"), #selector(toggleAutostart(_:)))
        rows["auto"] = auto; sub.addItem(auto)
        historyMenu.addItem(.separator())
        historyMenu.addItem(action(localized("清空功率记录", "Clear history"), #selector(clearHistory)))
        settings.submenu = sub; menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(action(localized("立即刷新", "Refresh now"), #selector(AppDelegate.refresh), "r"))
        sub.addItem(action(localized("关于 PowerMood", "About PowerMood"), #selector(about)))
        menu.addItem(action(localized("退出 PowerMood", "Quit PowerMood"), #selector(quit), "q"))
        item.menu = menu; syncSettings()
    }
    func action(_ title: String, _ selector: Selector, _ key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: selector, keyEquivalent: key); row.target = self; return row
    }
    func set(_ key: String, _ text: String, _ color: NSColor = .labelColor) {
        rows[key]?.attributedTitle = NSAttributedString(string: text, attributes: [.font: mono, .foregroundColor: color])
    }
    func syncSettings() {
        updateTiming()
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
    func menuWillOpen(_ menu: NSMenu) {
        syncSettings()
        if notificationDeliveryEnabled { refreshNotificationPermission(request: false) }
    }
}
