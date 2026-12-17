import AppKit

final class PreviewCanvas: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath.fill(bounds)
    }
}
func exportPreview(_ view: NSView, to url: URL, appearance: NSAppearance) throws {
    let window = NSWindow(contentRect: view.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
    window.appearance = appearance; window.backgroundColor = .windowBackgroundColor
    let canvas = PreviewCanvas(frame: view.bounds)
    canvas.addSubview(view); view.frame.origin = .zero
    window.contentView = canvas
    canvas.appearance = appearance; view.appearance = appearance
    canvas.layoutSubtreeIfNeeded(); canvas.display()
    let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
    canvas.cacheDisplay(in: canvas.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: url)
    view.removeFromSuperview(); window.contentView = nil
}
func uiPreviews() throws {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let suite = "local.powermood.preview." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let d = AppDelegate(defaults: prefs); d.buildMenu()
    defer { NSStatusBar.system.removeStatusItem(d.item) }
    let now = Date()
    var fixture: [String: Any] = ["Voltage": 12000, "InstantAmperage": 1225, "CurrentCapacity": 50, "ExternalConnected": true, "IsCharging": true, "NominalChargeCapacity": 4000, "AppleRawCurrentCapacity": 2000, "AdapterDetails": ["Watts": 40], "PowerTelemetryData": ["SystemPowerIn": 38200, "SystemLoad": 22100]]
    for (name, amps, external, soc, full) in [("charging", 1225, true, 50, false), ("discharging", -1025, false, 50, false), ("plugged", 0, true, 50, false), ("draining", -433, true, 50, false), ("full", 0, true, 100, true), ("unavailable", 0, false, 50, false)] {
        let load = name == "draining" ? 42800 : external ? (amps > 0 ? 22100 : 37000) : 12300
        fixture["PowerTelemetryData"] = ["SystemPowerIn": external ? 38200 : 0, "SystemLoad": load]
        fixture["InstantAmperage"] = amps; fixture["ExternalConnected"] = external
        fixture["CurrentCapacity"] = soc; fixture["FullyCharged"] = full; fixture["IsCharging"] = amps > 0
        let power = name == "unavailable" ? nil : parsePower(fixture)
        d.samples.removeAll()
        for offset in [10.0, 5.0, 0.0] { d.accept(power, date: now.addingTimeInterval(-offset)) }
        for (theme, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 323))
            let status = NSTextField(labelWithString: statusTitle(power, settings: StatusPreferences(), emoji: true, showPower: true, showPercentage: true, warning: name == "draining"))
            status.frame = NSRect(x: 16, y: 284, width: 288, height: 23); status.font = .systemFont(ofSize: 14, weight: .medium)
            canvas.addSubview(status)
            let title = NSTextField(labelWithString: localized("PowerMood · 演示数据", "PowerMood · Sample data"))
            title.frame = NSRect(x: 16, y: 259, width: 288, height: 18); title.font = .systemFont(ofSize: 11); title.textColor = .secondaryLabelColor
            canvas.addSubview(title)
            d.summaryView.frame.origin = NSPoint(x: 0, y: 4); canvas.addSubview(d.summaryView)
            try exportPreview(canvas, to: directory.appendingPathComponent("\(name)-\(theme).png"), appearance: NSAppearance(named: appearanceName)!)
            d.summaryView.removeFromSuperview()
        }
    }
    let energy = EnergyCheckController()
    energy.preparePreview()
    let energyView = energy.window!.contentView!
    for (theme, appearanceName) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
        try exportPreview(energyView, to: directory.appendingPathComponent("energy-\(theme).png"), appearance: NSAppearance(named: appearanceName)!)
    }
    energy.preparePreview(expanded: true)
    try exportPreview(energyView, to: directory.appendingPathComponent("energy-expanded-light.png"), appearance: NSAppearance(named: .aqua)!)
    energy.close()
    print(localized("预览已导出：", "Previews saved to ") + directory.path)
}
