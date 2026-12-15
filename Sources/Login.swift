import AppKit

extension AppDelegate {
    var agentURL: URL { agentOverride ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/org.powermood.PowerMood.login.plist") }
    var autostartOn: Bool {
        guard let data = try? Data(contentsOf: agentURL),
              let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = p["ProgramArguments"] as? [String], args.first == Bundle.main.executableURL?.path else { return false }
        return p["RunAtLoad"] as? Bool == true
    }
    func setAutostart(_ on: Bool) throws {
        if on {
            guard let exe = Bundle.main.executableURL, FileManager.default.isExecutableFile(atPath: exe.path) else {
                throw NSError(domain: "PowerMon", code: 1, userInfo: [NSLocalizedDescriptionKey: localized("应用可执行文件不存在", "App executable missing")])
            }
            try FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let p: [String: Any] = ["Label": "org.powermood.PowerMood.login", "ProgramArguments": [exe.path], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua"]
            let data = try PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)
            try data.write(to: agentURL, options: .atomic)
            guard autostartOn else { throw NSError(domain: "PowerMon", code: 2, userInfo: [NSLocalizedDescriptionKey: localized("自启动配置验证失败", "Could not verify login item")]) }
        } else if FileManager.default.fileExists(atPath: agentURL.path) { try FileManager.default.removeItem(at: agentURL) }
    }
    @objc func toggleAutostart(_ sender: NSMenuItem) {
        do { try setAutostart(!autostartOn); syncSettings() }
        catch { let alert = NSAlert(); alert.messageText = localized("无法更新自启动设置", "Could not update login item"); alert.informativeText = error.localizedDescription; alert.runModal(); syncSettings() }
    }
}
