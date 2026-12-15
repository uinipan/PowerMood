import AppKit

extension AppDelegate {
    func render(_ date: Date = Date()) {
        updateSummary(lastPower, date: date)
        item.button?.image = emojiIcon ? nil : statusIcon(lastPower, settings: statusPreferences)
        item.button?.imagePosition = .imageLeading
        item.button?.title = statusTitle(lastPower, settings: statusPreferences, emoji: emojiIcon,
                                        showPower: showPower, showPercentage: showPercentage,
                                        warning: drainAlerts && drainMonitor.confirmed)
        set("header", "PowerMood", .secondaryLabelColor)
        guard let p = lastPower else {
            item.button?.toolTip = localized("PowerMood：电池数据暂不可用", "PowerMood · Battery data unavailable")
            for key in ["ac", "pdo", "tele", "detail", "health", "temperature", "cycles", "capacity", "updated", "voltage", "current", "adapterVoltage", "adapterCurrent", "trend", "charge", "discharge"] { set(key, localized("暂不可用", "Unavailable"), .secondaryLabelColor) }
            return
        }
        let watts = batteryWatts(p.watts)
        item.button?.toolTip = localized("电池实测功率 \(watts) · 正值充入，负值放出；不代表充电器实际输入", "Battery power \(watts) · Positive charges, negative discharges. Adapter input is separate.")
        if drainAlerts && ExternalDrainMonitor.draining(p) {
            set("header", localized("⚠️ 接电但正在掉电", "⚠️ Draining while plugged in"), .systemOrange)
        }
        if p.external == true {
            set("ac", localized("电源报告能力：\(integer(p.adapter?.watts)) W", "Adapter rating: \(integer(p.adapter?.watts)) W"))
            set("tele", localized("系统负载：\(fmt(p.load)) W", "System load: \(fmt(p.load)) W"))
            set("adapterVoltage", localized("电源档位电压：\(fmt(p.adapter?.voltage.map { Double($0) / 1000 })) V", "Adapter voltage: \(fmt(p.adapter?.voltage.map { Double($0) / 1000 })) V"))
            set("adapterCurrent", localized("电源档位电流：\(fmt(p.adapter?.current.map { Double($0) / 1000 })) A", "Adapter current: \(fmt(p.adapter?.current.map { Double($0) / 1000 })) A"))
            let pdos = p.adapter?.pdo.map { "\(fmt(Double($0.voltage) / 1000))V / \(fmt(Double($0.current) / 1000))A" }.joined(separator: "；") ?? ""
            set("pdo", localized("支持档位：", "Power profiles: ") + (pdos.isEmpty ? localized("未知", "Unknown") : pdos))
        } else {
            for key in ["ac", "adapterVoltage", "adapterCurrent", "pdo"] { set(key, p.external == false ? localized("未接通电源", "On battery") : localized("电源状态未知", "Power source unknown"), .secondaryLabelColor) }
            set("tele", localized("系统负载：\(fmt(p.load)) W", "System load: \(fmt(p.load)) W"))
        }
        set("detail", localized("电池实测功率：", "Battery power: ") + watts)
        set("health", localized("健康度：\(fmt(p.health))%", "Health: \(fmt(p.health))%"))
        set("temperature", localized("温度：\(fmt(p.temperature)) °C", "Temperature: \(fmt(p.temperature)) °C"))
        set("cycles", localized("循环：\(integer(p.cycles)) 次", "Cycles: \(integer(p.cycles))"))
        set("capacity", localized("满充 / 设计容量：\(integer(p.full)) / \(integer(p.design)) mAh", "Full / design: \(integer(p.full)) / \(integer(p.design)) mAh"))
        set("updated", localized("更新于：", "Updated: ") + (lastSuccess.map { timeFmt.string(from: $0) } ?? localized("未知", "Unknown")), .secondaryLabelColor)
        set("voltage", localized("电池电压：\(fmt(p.voltage.map { Double($0) / 1000 }, "%.2f")) V", "Battery voltage: \(fmt(p.voltage.map { Double($0) / 1000 }, "%.2f")) V"))
        set("current", localized("电池电流：\(integer(p.current)) mA", "Battery current: \(integer(p.current)) mA"))
        let seconds = Int(date.timeIntervalSince(samples.first?.date ?? date))
        set("trend", localized("📈 最近 \(seconds)秒 · 本次峰值充 \(fmt(maxCharge))W / 放 \(fmt(maxDischarge))W", "📈 Last \(seconds)s · Peak in \(fmt(maxCharge))W / out \(fmt(maxDischarge))W"), .secondaryLabelColor)
        set("charge", localized("  充 + ", "  In + ") + spark(samples.map(\.watts), charging: true), .systemGreen)
        set("discharge", localized("  放 − ", " Out − ") + spark(samples.map(\.watts), charging: false), .systemOrange)
    }
}
