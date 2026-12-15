import AppKit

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
