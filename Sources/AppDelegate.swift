import AppKit
import UserNotifications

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
    var notificationStatus = localized("通知权限：检查中", "Checking permissions")
    var drainAlerts: Bool { defaults.object(forKey: "externalDrainAlerts") as? Bool ?? true }
    var maxCharge = 0.0; var maxDischarge = 0.0
    var rows: [String: NSMenuItem] = [:]
    var summaryLabels: [String: NSTextField] = [:]
    let summaryView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 250))
    let chargeBar = NSProgressIndicator(frame: NSRect(x: 16, y: 103, width: 288, height: 8))
    var intervalItems: [NSMenuItem] = []; var iconItems: [NSMenuItem] = []; var presetItems: [NSMenuItem] = []
    static let intervals = [2, 5, 10]
    let intervalPicker = NSSegmentedControl()
    let timingLabel = NSTextField(labelWithString: "")
    var previousAutomaticSample: TimeInterval?
    var measuredInterval: TimeInterval?
    var interval: Double {
        let value = defaults.double(forKey: "refreshInterval")
        return Self.intervals.contains { Double($0) == value } ? value : 2
    }
    var showPercentage: Bool { defaults.bool(forKey: "showPercentage") }
    var showPower: Bool { defaults.object(forKey: "showPower") as? Bool ?? true }
    var emojiIcon: Bool { defaults.object(forKey: "iconStyle") == nil || defaults.integer(forKey: "iconStyle") == 1 }
    var statusPreferences: StatusPreferences { StatusPreferences.load(defaults) }
    let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
    let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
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
    func startTimer() {
        timer?.invalidate()
        previousAutomaticSample = nil
        measuredInterval = nil
        updateTiming()
        let t = Timer(fire: Date().addingTimeInterval(interval), interval: interval, repeats: true) { [weak self] _ in
            self?.tick(automatic: true)
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    @objc func sleepNow() { sleeping = true; drainMonitor.resetContinuity(); generation += 1; timer?.invalidate(); timer = nil }
    @objc func wakeNow() { sleeping = false; drainMonitor.resetContinuity(); generation += 1; samples.removeAll(); startTimer(); tick() }
    @objc func refresh() { tick() }
    func tick(automatic: Bool = false) {
        guard !busy && !sleeping else { return }
        busy = true; let version = generation
        worker.async { [weak self] in
            let power = readPower(); let date = Date()
            let uptime = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                guard version == self.generation && !self.sleeping else { if !self.sleeping { self.tick() }; return }
                if automatic {
                    self.recordAutomaticSample(uptime)
                }
                self.accept(power, date: date)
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
    @objc func showEnergyCheck() {
        if energyCheckController == nil { energyCheckController = EnergyCheckController() }
        energyCheckController?.present()
    }
    @objc func quit() { timer?.invalidate(); NSStatusBar.system.removeStatusItem(item); NSApp.terminate(nil) }
}
