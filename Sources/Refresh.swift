import AppKit

extension AppDelegate {
    func buildTimingControls() {
        let title = localized("自动刷新", "Auto-refresh")
        let label = NSTextField(labelWithString: title)
        label.frame = NSRect(x: 16, y: 32, width: 112, height: 20)
        label.font = .systemFont(ofSize: 13)
        summaryView.addSubview(label)

        intervalPicker.frame = NSRect(x: 130, y: 28, width: 176, height: 28)
        intervalPicker.trackingMode = .selectOne
        intervalPicker.segmentCount = Self.intervals.count
        for (index, seconds) in Self.intervals.enumerated() {
            intervalPicker.setLabel(localized("\(seconds) 秒", "\(seconds) s"), forSegment: index)
            intervalPicker.setWidth(54, forSegment: index)
        }
        intervalPicker.setAccessibilityLabel(title)
        intervalPicker.target = self
        intervalPicker.action = #selector(selectInterval(_:))
        summaryView.addSubview(intervalPicker)

        timingLabel.frame = NSRect(x: 16, y: 6, width: 288, height: 18)
        timingLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        timingLabel.textColor = .secondaryLabelColor
        summaryView.addSubview(timingLabel)
    }

    @objc func selectInterval(_ sender: NSSegmentedControl) {
        guard Self.intervals.indices.contains(sender.selectedSegment) else { return }
        setInterval(Self.intervals[sender.selectedSegment])
    }

    func setInterval(_ seconds: Int) {
        guard Self.intervals.contains(seconds), Double(seconds) != interval else { return }
        defaults.set(seconds, forKey: "refreshInterval")
        generation += 1
        if !sleeping { startTimer() }
        syncSettings()
        tick()
    }

    func recordAutomaticSample(_ uptime: TimeInterval) {
        measuredInterval = previousAutomaticSample.map { uptime - $0 }
        previousAutomaticSample = uptime
        updateTiming()
    }

    func updateTiming() {
        guard intervalPicker.segmentCount == Self.intervals.count else { return }
        intervalPicker.selectedSegment = Self.intervals.firstIndex(of: Int(interval)) ?? 0
        let target = Int(interval)
        let actual = measuredInterval.map { String(format: "%.1f", $0) }
        let detail = actual.map { gap in localized("最近两次间隔 \(gap) 秒", "Last gap \(gap) s") }
            ?? localized("正在测量…", "Measuring…")
        timingLabel.stringValue = localized("每 \(target) 秒刷新 · ", "Every \(target) s · ") + detail
    }
}
