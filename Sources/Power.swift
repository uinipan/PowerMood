import AppKit

import IOKit
func number(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber else { return nil }
    // IORegistry 把负电流作为 UInt64 的补码输出。
    return Int(Int64(bitPattern: n.uint64Value))
}
func flag(_ value: Any?) -> Bool? { (value as? NSNumber)?.boolValue }
func positive(_ value: Any?) -> Int? { guard let n = number(value), n > 0 else { return nil }; return n }
func fmt(_ value: Double?, _ format: String = "%.1f") -> String {
    value.map { String(format: format, $0) } ?? "—"
}
func integer(_ value: Int?) -> String { value.map(String.init) ?? "—" }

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
