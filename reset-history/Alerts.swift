import AppKit
import UserNotifications

// Launch Services gives alerts their own identity and notification preference.
// No background run loop between checks. No account data in process arguments.
private final class Alerts: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    struct Alert: Decodable {
        let identifier, title, body: String
        let expires: Double
    }

    let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cost Lens/Reset History")
    let center = UNUserNotificationCenter.current()
    var opening = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        center.delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if args.contains("--request") {
            center.requestAuthorization(options: [.alert]) { _, _ in self.check(send: false) }
        } else if args.contains("--send") || args.contains("--status") {
            check(send: args.contains("--send"))
        } else {
            // Give the notification response delegate time to handle a cold start.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                if !self.opening { NSApp.terminate(nil) }
            }
        }
    }

    func finish(_ status: String) {
        try? Data(status.utf8).write(to: folder.appendingPathComponent("notification-status"), options: .atomic)
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    func check(send: Bool) {
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                if send { self.post() }
                else { self.finish("allowed") }
            case .denied: self.finish("denied")
            case .notDetermined: self.finish("pending")
            @unknown default: self.finish("unknown")
            }
        }
    }

    func post() {
        let path = folder.appendingPathComponent("notification.json")
        guard let data = try? Data(contentsOf: path),
              let alert = try? JSONDecoder().decode(Alert.self, from: data),
              alert.expires > Date().timeIntervalSince1970 else { return finish("failed") }
        do { try FileManager.default.removeItem(at: path) }
        catch { return finish("failed") }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        let request = UNNotificationRequest(identifier: alert.identifier, content: content, trigger: nil)
        center.add(request) { error in self.finish(error == nil ? "submitted" : "failed") }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            DispatchQueue.main.async {
                self.opening = true
                done()
                self.openHistory()
            }
        } else { done() }
    }

    // An old banner may be clicked after switching workspaces. Recheck the
    // account against the same local pin that protects the menu bar link.
    func openHistory() {
        let probe = Process(), pipe = Pipe()
        probe.executableURL = folder.appendingPathComponent("bin/probe")
        probe.standardOutput = pipe
        probe.standardError = FileHandle.nullDevice
        do { try probe.run() } catch { NSApp.terminate(nil); return }
        DispatchQueue.global().async {
            struct Owner: Decodable { let scope: String }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let owner = try? JSONDecoder().decode(Owner.self, from: data)
            let pin = try? String(contentsOf: self.folder.appendingPathComponent("account"), encoding: .utf8)
            DispatchQueue.main.async {
                guard let pin, pin.count == 64, owner?.scope == pin else { NSApp.terminate(nil); return }
                self.showDashboard()
            }
        }
    }

    private func showDashboard() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: SignedUpdate.bundleID)
        if running.contains(where: { $0.bundleURL.map(SignedUpdate.supported) == true }) {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("local.costlens.ResetAlerts.openHistory"), object: nil,
                userInfo: nil, deliverImmediately: true)
            NSApp.terminate(nil)
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                let app = SignedUpdate.installLocations.first { url in
                    guard Bundle(url: url)?.bundleIdentifier == SignedUpdate.bundleID else { return false }
                    return (try? SignedUpdate.verifySignature(url, image: false)) != nil
                }
                DispatchQueue.main.async {
                    guard let app else { NSApp.terminate(nil); return }
                    let config = NSWorkspace.OpenConfiguration()
                    config.arguments = ["--reset-history"]
                    NSWorkspace.shared.openApplication(at: app, configuration: config) { _, _ in
                        DispatchQueue.main.async { NSApp.terminate(nil) }
                    }
                }
            }
        }
    }
}

@main private enum AlertLauncher {
    @MainActor static func main() {
        umask(0o077)
        let delegate = Alerts()
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
