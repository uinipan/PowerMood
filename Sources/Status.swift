import AppKit

enum StatusPresets {
    static let names = [localized("颜色：🔴 → 🟡 → 🟢", "Colors: 🔴 → 🟡 → 🟢"), localized("电池天气：🪫 → 🌤️ → 🔋", "Weather: 🪫 → 🌤️ → 🔋"), localized("心情：😴 → 🙂 → 😎", "Mood: 😴 → 🙂 → 😎")]
    static let levels = [["🔴", "🟡", "🟢"], ["🪫", "🌤️", "🔋"], ["😴", "🙂", "😎"]]
    // 每行只提供对应状态的标记；自定义文字仍可直接输入。
    static let choices = [
        ["🔴", "🪫", "😴", localized("低", "Low")],
        ["🟡", "🌤️", "🙂", localized("中", "Mid")],
        ["🟢", "🔋", "😎", localized("高", "High")],
        ["⚡", localized("充", "In"), localized("充电中", "Charging")],
        ["🔌", localized("接电", "AC"), localized("未充电", "Idle")],
        ["✅", localized("满", "Full"), localized("已充满", "Full")],
        ["⚪", "❔", localized("未知", "Unknown")]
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
        guard valid else { throw NSError(domain: "PowerMon", code: 3, userInfo: [NSLocalizedDescriptionKey: localized("电量阈值或显示文字无效", "Invalid thresholds or labels")]) }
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
