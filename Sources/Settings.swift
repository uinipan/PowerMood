import AppKit

extension AppDelegate {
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
            let alert = NSAlert(); alert.messageText = localized("无法保存预设", "Could not save preset"); alert.informativeText = error.localizedDescription; alert.runModal()
        }
    }
    @objc func customizeStatus() {
        let alert = NSAlert()
        defer { alert.window.orderOut(nil) }
        alert.messageText = localized("自定义菜单栏状态", "Customize menu bar")
        alert.informativeText = localized("低电量：≤下限；高电量：≥上限；中间为中电量。\n可选择 Emoji，或直接输入短文字。每项最多 8 个字符。", "Low and high include the thresholds. Choose an emoji or type up to eight characters per label.")
        alert.addButton(withTitle: localized("保存", "Save"))
        alert.addButton(withTitle: localized("取消", "Cancel"))
        alert.addButton(withTitle: localized("恢复默认", "Reset"))
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 370))
        func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat) {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: y, width: width, height: 22); view.addSubview(field)
        }
        label(localized("低电量 ≤（%）", "Low ≤ (%)"), x: 0, y: 340, width: 135)
        let low = NSTextField(frame: NSRect(x: 140, y: 340, width: 60, height: 24)); view.addSubview(low)
        label(localized("高电量 ≥（%）", "High ≥ (%)"), x: 215, y: 340, width: 135)
        let high = NSTextField(frame: NSRect(x: 355, y: 340, width: 60, height: 24)); view.addSubview(high)
        var boxes: [NSComboBox] = []
        let captions = [localized("低电量标记", "Low"), localized("中电量标记", "Medium"), localized("高电量标记", "High"), localized("充电中前缀", "Charging"), localized("接电未充电前缀", "Plugged in"), localized("已充满前缀", "Full"), localized("数据未知标记", "Unknown")]
        for (i, caption) in captions.enumerated() {
            let y = CGFloat(300 - i * 36)
            label(caption, x: 0, y: y, width: 170)
            let box = NSComboBox(frame: NSRect(x: 180, y: y, width: 240, height: 26))
            box.isEditable = true; box.completes = false; box.addItems(withObjectValues: StatusPresets.choices[i])
            view.addSubview(box); boxes.append(box)
        }
        label(localized("充电状态前缀可留空。百分比、功率在菜单中独立开关。", "Prefixes are optional. Toggle power and percentage in Menu bar."), x: 0, y: 42, width: 450)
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
            if response == .alertThirdButtonReturn { fill(StatusPreferences()); errorLabel.stringValue = localized("已填入默认设置，点击保存生效。", "Defaults restored. Save to apply."); continue }
            alert.window.makeFirstResponder(nil)
            guard let lowValue = Int(low.stringValue.trimmingCharacters(in: .whitespaces)),
                  let highValue = Int(high.stringValue.trimmingCharacters(in: .whitespaces)),
                  (0...99).contains(lowValue), (1...100).contains(highValue), lowValue < highValue else {
                errorLabel.stringValue = localized("请输入 0–100 的整数，下限必须小于上限。", "Use whole numbers from 0 to 100. Low must be below high."); continue
            }
            let texts = boxes.map { $0.stringValue.trimmingCharacters(in: .whitespaces) }
            var settings = StatusPreferences()
            settings.low = lowValue; settings.high = highValue
            settings.lowText = texts[0]; settings.middleText = texts[1]; settings.highText = texts[2]
            settings.charging = texts[3]; settings.plugged = texts[4]; settings.full = texts[5]; settings.unknown = texts[6]
            guard settings.valid else { errorLabel.stringValue = localized("电量标记不能为空；每项最多 8 字符，不能换行。", "Enter level labels. Use up to eight characters on one line."); continue }
            do {
                try settings.save(defaults)
                // 输入的 Emoji 或文字保存后立即用于菜单栏。
                defaults.set(1, forKey: "iconStyle")
                syncSettings(); render(); return
            } catch { errorLabel.stringValue = localized("保存失败：", "Could not save: ") + error.localizedDescription }
        }
    }

    @objc func clearHistory() { samples.removeAll(); maxCharge = 0; maxDischarge = 0; render() }
    @objc func about() {
        let alert = NSAlert(); alert.messageText = "PowerMood 2.4.0"
        alert.informativeText = localized("电池与电源监控\n\n协商功率是电源档位的能力，实际输入来自系统遥测。电池功率正值为充电、负值为放电。\n健康度 = 满充容量 ÷ 设计容量，优先使用 NominalChargeCapacity。\n时间按近期平均电流估算，会受负载、温度和充电末段影响。", "Battery and power monitor\n\nAdapter rating is capacity, input is measured. Positive battery power means charging. Health compares full and design capacity. Time estimates vary with load and temperature.")
        alert.runModal()
    }
}
