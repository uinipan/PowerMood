import AppKit

extension AppDelegate {
    func buildSummary() {
        func label(_ key: String, _ rect: NSRect, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) {
            let field = NSTextField(labelWithString: "—")
            field.frame = rect; field.font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            field.textColor = secondary ? .secondaryLabelColor : .labelColor
            field.lineBreakMode = .byTruncatingTail
            summaryView.addSubview(field); summaryLabels[key] = field
        }
        label("soc", NSRect(x: 16, y: 150, width: 122, height: 36), size: 29, weight: .semibold)
        label("state", NSRect(x: 108, y: 158, width: 196, height: 20), size: 12, weight: .medium)
        summaryLabels["state"]?.alignment = .right
        chargeBar.isIndeterminate = false; chargeBar.minValue = 0; chargeBar.maxValue = 100; chargeBar.style = .bar
        chargeBar.frame.origin.y = 134; summaryView.addSubview(chargeBar)
        label("powerLabel", NSRect(x: 16, y: 98, width: 110, height: 22), size: 13, secondary: true)
        label("power", NSRect(x: 132, y: 88, width: 172, height: 36), size: 24, weight: .medium)
        summaryLabels["power"]?.alignment = .right
        label("eta", NSRect(x: 16, y: 65, width: 288, height: 20), size: 12, secondary: true)
        label("input", NSRect(x: 16, y: 36, width: 288, height: 18), size: 12, secondary: true)
        label("adapter", NSRect(x: 16, y: 14, width: 288, height: 18), size: 12, secondary: true)
        for view in summaryView.subviews { view.frame.origin.y += 56 }
        buildTimingControls()
        summaryLabels["adapter"]?.toolTip = localized("当前电源向 Mac 报告的功率能力，不代表实时输出。", "Reported adapter capacity, not live output.")
        summaryLabels["input"]?.toolTip = localized("实际输入是整机输入；系统用电来自系统负载遥测。两者差值不严格等于电池充入功率。", "Input powers the entire Mac. Subtracting system load only approximates battery power.")
        summaryLabels["power"]?.toolTip = localized("电池电压 × 瞬时电流，表示电池实测充入或放出功率。", "Voltage × current at the battery.")
    }
    func updateSummary(_ power: Power?, date: Date) {
        summaryLabels["soc"]?.stringValue = power?.soc.map { "\($0)%" } ?? "—%"
        chargeBar.doubleValue = Double(power?.soc ?? 0)
        let draining = ExternalDrainMonitor.draining(power)
        let states: [BatteryState: String] = [.charging: localized("充电中", "Charging"), .full: localized("已充满", "Full"), .plugged: localized("接电 · 未充电", "Plugged in · Idle"), .discharging: localized("使用电池", "On battery"), .unknown: localized("状态未知", "Unknown")]
        summaryLabels["state"]?.stringValue = draining ? localized("接电但正在掉电", "Draining on power") : power.flatMap { states[$0.state] } ?? localized("数据暂不可用", "Data unavailable")
        summaryLabels["state"]?.textColor = draining ? .systemOrange : .labelColor
        let watts = power?.watts
        summaryLabels["powerLabel"]?.stringValue = watts.map { $0 < -0.05 ? localized("电池放出", "Discharging") : $0 > 0.05 ? localized("电池充入", "Charging") : localized("电池功率", "Battery power") } ?? localized("电池功率", "Battery power")
        summaryLabels["power"]?.stringValue = batteryWatts(watts.map(abs), unit: " W")
        func reading(_ value: Double?) -> String {
            value.map { fmt($0) + "W" } ?? "—"
        }
        let eta: String
        switch power?.state {
        case .full where !draining: eta = localized("已充满，无需继续充电", "Battery fully charged")
        case .plugged where !draining: eta = localized("已接通电源，电池暂停充电", "Connected, charging paused")
        case _ where draining: eta = localized("请检查电源和线缆，或降低负载", "Check the cable or reduce the load")
        case .none: eta = localized("未读取到电池，请稍后刷新", "No battery detected. Try refreshing.")
        default: eta = power.map { estimate($0, samples, now: date) } ?? "—"
        }
        summaryLabels["eta"]?.stringValue = eta
        summaryLabels["input"]?.isHidden = power == nil
        let load = localized("系统用电 \(reading(power?.load))", "System \(reading(power?.load))")
        let input = localized("实际输入 \(reading(power?.input))", "Input \(reading(power?.input))")
        summaryLabels["input"]?.stringValue = power == nil ? "" : power?.external == true ? input + " · " + load : load
        summaryLabels["adapter"]?.isHidden = power?.external != true
        let capacity = power?.adapter?.watts.map { String($0) + "W" } ?? "—"
        summaryLabels["adapter"]?.stringValue = power?.external == true ? localized("电源能力 \(capacity)", "Adapter rating \(capacity)") : ""
        chargeBar.isHidden = power?.soc == nil
        chargeBar.setAccessibilityLabel(localized("电池电量", "Battery level"))
        let description = ["soc", "state", "powerLabel", "power", "eta"].compactMap { summaryLabels[$0]?.stringValue }
        item.button?.setAccessibilityLabel("PowerMood · " + description.joined(separator: ", "))
    }
}
