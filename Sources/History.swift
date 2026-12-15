import AppKit

struct Sample { let date: Date; let watts: Double?; let current: Int?; let state: BatteryState }
func estimate(_ p: Power, _ samples: [Sample], now: Date) -> String {
    let recent = samples.filter { now.timeIntervalSince($0.date) <= 60 && $0.state == p.state }.compactMap(\.current)
    guard recent.count >= 3, let full = p.full else { return localized("正在估算剩余时间…", "Estimating time…") }
    let average = recent.map(Double.init).reduce(0, +) / Double(recent.count)
    let remaining = p.remaining.map(Double.init) ?? p.soc.map { Double(full) * Double($0) / 100 }
    guard let r = remaining else { return localized("预计时间：未知", "Time unavailable") }
    var hours: Double; var label: String
    if p.state == .charging && average > 50 { hours = max(0, Double(full) - r) / average; label = localized("充满约需", "Time to full, about") }
    else if p.state == .discharging && average < -50 { hours = max(0, r) / -average; label = localized("剩余续航约", "Time left, about") }
    else { return localized("电流过低，暂无法估算", "Current too low to estimate") }
    guard hours.isFinite && hours < 48 else { return localized("预计时间：暂无法可靠估算", "No reliable estimate yet") }
    let minutes = Int((hours * 60).rounded())
    return localized("\(label) \(minutes / 60)小时\(minutes % 60)分钟", "\(label) \(minutes / 60)h \(minutes % 60)m")
}
func spark(_ values: [Double?], charging: Bool) -> String {
    let levels = Array("▁▂▃▄▅▆▇█")
    let peak = max(1, values.compactMap { $0 }.map(abs).max() ?? 1)
    // Keep the full time span and the strongest reading in each direction.
    let width = min(36, values.count)
    let bins: [Double?] = (0..<width).map { i in
        let start = i * values.count / width
        let end = (i + 1) * values.count / width
        let readings = values[start..<end].compactMap { $0 }
        return charging ? readings.max() : readings.min()
    }
    return String(bins.map { value in
        guard let v = value else { return Character("·") }
        let magnitude = charging ? max(0, v) : max(0, -v)
        return levels[min(7, Int(magnitude / peak * 7))]
    })
}

// Pure state machine: no notifications, timers or preferences in the detection logic.
