import AppKit
import UserNotifications

extension AppDelegate {
    func refreshNotificationPermission(request: Bool) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            if request && settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    DispatchQueue.main.async {
                        if granted { self?.drainMonitor = ExternalDrainMonitor() }
                        self?.refreshNotificationPermission(request: false)
                    }
                }
                return
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    self.notificationStatus = settings.alertSetting == .enabled ? localized("系统通知：已允许", "Notifications allowed") : localized("通知横幅未开启", "Banners disabled")
                case .denied: self.notificationStatus = localized("系统通知未允许（点击设置）", "Notifications off (open settings)")
                default: self.notificationStatus = localized("允许系统通知", "Allow notifications")
                }
                self.syncSettings()
            }
        }
    }
    @objc func toggleDrainAlerts() {
        defaults.set(!drainAlerts, forKey: "externalDrainAlerts")
        drainMonitor = ExternalDrainMonitor()
        if drainAlerts && notificationDeliveryEnabled { refreshNotificationPermission(request: true) }
        syncSettings(); render(); tick()
    }
    @objc func notificationPermission() {
        refreshNotificationPermission(request: true)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            if settings.authorizationStatus != .notDetermined {
                DispatchQueue.main.async {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications?id=org.powermood.PowerMood") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }
    func sendDrainNotification(_ power: Power?, test: Bool = false) {
        guard notificationDeliveryEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = test ? localized("PowerMood · 测试提醒", "PowerMood · Test alert") : localized("⚠️ 接着电源，电池却在掉电", "⚠️ Draining while plugged in")
        let percent = power?.soc.map { "\($0)%" } ?? "—"
        content.body = test ? localized("提醒已正常发送。接电后持续放电时，会在这里提醒你。", "Alerts work. You will be notified if the battery keeps draining on external power.") :
            localized("剩余电量 \(percent)，电池功率 \(fmt(power?.watts)) W。请检查充电器、线缆，或降低负载。", "Battery \(percent), power \(fmt(power?.watts)) W. Check the charger and cable or reduce the load.")
        content.sound = .default
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { [weak self] settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                if test && settings.authorizationStatus == .notDetermined {
                    center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        DispatchQueue.main.async {
                            self?.refreshNotificationPermission(request: false)
                            if granted { self?.sendDrainNotification(nil, test: true) }
                        }
                    }
                } else {
                    DispatchQueue.main.async { self?.refreshNotificationPermission(request: false) }
                }
                return
            }
            center.add(UNNotificationRequest(identifier: test ? "drain-test" : "external-drain", content: content, trigger: nil)) { error in
                if let error = error {
                    DispatchQueue.main.async {
                        self?.notificationStatus = localized("通知发送失败：", "Notification failed: ") + error.localizedDescription
                        self?.syncSettings()
                    }
                }
            }
        }
    }
    @objc func testDrainNotification() { sendDrainNotification(nil, test: true) }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.item.button?.performClick(nil) }
        completionHandler()
    }
}
