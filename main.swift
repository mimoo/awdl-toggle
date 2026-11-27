import AppKit
import Darwin

let interfaceName = "awdl0"
let ifconfigPath = "/sbin/ifconfig"
let sudoPath = "/usr/bin/sudo"
let sudoersPath = "/etc/sudoers.d/awdl-toggle"
let bundleID = "local.awdl-toggle"
let launchAgentURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/LaunchAgents/\(bundleID).plist")

func awdlIsUp() -> Bool? {
    var head: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head) == 0 else { return nil }
    defer { freeifaddrs(head) }
    var cursor = head
    while let entry = cursor {
        if String(cString: entry.pointee.ifa_name) == interfaceName {
            return entry.pointee.ifa_flags & UInt32(IFF_UP) != 0
        }
        cursor = entry.pointee.ifa_next
    }
    return nil
}

struct CommandResult {
    let status: Int32
    let output: String

    var summary: String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "exit status \(status)" : trimmed
    }
}

func runCommand(_ path: String, _ arguments: [String]) -> CommandResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
    } catch {
        return CommandResult(status: -1, output: "Could not run \(path): \(error.localizedDescription)")
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
}

func hasPasswordFreeAccess() -> Bool {
    ["down", "up"].allSatisfy {
        runCommand(sudoPath, ["-n", "-l", ifconfigPath, interfaceName, $0]).status == 0
    }
}

func setAWDL(up: Bool) -> CommandResult {
    runCommand(sudoPath, ["-n", ifconfigPath, interfaceName, up ? "up" : "down"])
}

enum SetupResult {
    case installed
    case cancelled
    case failed(String)
}

func appleScriptString(_ text: String) -> String {
    "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

func installPasswordFreeAccess() -> SetupResult {
    let user = NSUserName()
    guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
        return .failed("Your account name contains characters this setup does not handle.")
    }
    let rule = "\(user) ALL=(root) NOPASSWD: \(ifconfigPath) \(interfaceName) down, \(ifconfigPath) \(interfaceName) up"
    let steps = [
        "/bin/echo '\(rule)' > \"$f\"",
        "/usr/sbin/visudo -cf \"$f\" >/dev/null",
        "/bin/mkdir -p /etc/sudoers.d",
        "/usr/sbin/chown root:wheel \"$f\"",
        "/bin/chmod 0440 \"$f\"",
        "/bin/mv \"$f\" \(sudoersPath)",
    ].joined(separator: " && ")
    let shell = "f=$(/usr/bin/mktemp /tmp/awdl-toggle.XXXXXX) && { \(steps) || { /bin/rm -f \"$f\"; exit 1; }; }"
    let prompt = "AWDL Toggle needs your password once, so it can switch AWDL on and off without asking again."
    let source = "do shell script \(appleScriptString(shell)) with prompt \(appleScriptString(prompt)) with administrator privileges"

    var errorInfo: NSDictionary?
    guard let script = NSAppleScript(source: source) else {
        return .failed("Could not prepare the setup script.")
    }
    script.executeAndReturnError(&errorInfo)
    if let errorInfo {
        if errorInfo[NSAppleScript.errorNumber] as? Int == -128 {
            return .cancelled
        }
        return .failed(errorInfo[NSAppleScript.errorMessage] as? String ?? "Unknown error.")
    }
    guard hasPasswordFreeAccess() else {
        return .failed("The rule was installed at \(sudoersPath), but sudo did not pick it up.")
    }
    return .installed
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var lastKnownUp: Bool?
    private var shownIconState: Bool??
    private var accessReady = false
    private var lastError: String?

    private let comebackFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private var keepOff: Bool {
        get { defaults.bool(forKey: "keepOff") }
        set { defaults.set(newValue, forKey: "keepOff") }
    }

    private var comebacks: [[String: Any]] {
        get { defaults.array(forKey: "comebacks") as? [[String: Any]] ?? [] }
        set { defaults.set(Array(newValue.suffix(50)), forKey: "comebacks") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
            NSApp.terminate(nil)
            return
        }
        menu.delegate = self
        statusItem.menu = menu
        accessReady = hasPasswordFreeAccess()
        lastKnownUp = awdlIsUp()
        tick()
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick() {
        let up = awdlIsUp()
        if up == true, lastKnownUp == false {
            recordComeback()
        }
        lastKnownUp = up
        if up == true, keepOff, accessReady {
            let result = setAWDL(up: false)
            if result.status == 0 {
                lastKnownUp = false
                lastError = nil
            } else {
                lastError = result.summary
                accessReady = hasPasswordFreeAccess()
            }
        }
        updateIcon()
    }

    private func recordComeback() {
        var entry: [String: Any] = ["time": Date().timeIntervalSince1970]
        if let app = NSWorkspace.shared.frontmostApplication?.localizedName {
            entry["app"] = app
        }
        comebacks = comebacks + [entry]
    }

    private func updateIcon() {
        let state = lastKnownUp
        guard shownIconState != .some(state) else { return }
        shownIconState = .some(state)
        let description: String
        switch state {
        case .some(true): description = "AWDL on"
        case .some(false): description = "AWDL off"
        case .none: description = "AWDL status unknown"
        }
        let symbol = state == false ? "antenna.radiowaves.left.and.right.slash" : "antenna.radiowaves.left.and.right"
        guard let button = statusItem.button else { return }
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: description) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = state == false ? "AWDL off" : "AWDL"
        }
        button.toolTip = description
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let up = awdlIsUp()

        var header: String
        switch up {
        case .some(true): header = "AWDL is on"
        case .some(false): header = "AWDL is off"
        case .none: header = "AWDL status unknown"
        }
        if keepOff { header += " (kept off)" }
        menu.addItem(disabledItem(header))
        if let lastError {
            menu.addItem(disabledItem("Last error: \(lastError)"))
        }

        menu.addItem(actionItem(up == false ? "Turn On" : "Turn Off", #selector(toggleAWDL)))
        let keepOffItem = actionItem("Keep Off Automatically", #selector(toggleKeepOff))
        keepOffItem.state = keepOff ? .on : .off
        menu.addItem(keepOffItem)

        menu.addItem(.separator())
        let history = comebacks
        if history.isEmpty {
            menu.addItem(disabledItem("macOS has not turned it back on yet"))
        } else {
            let historyItem = NSMenuItem(title: "Turned back on by macOS (\(history.count))", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for entry in history.reversed() {
                let time = Date(timeIntervalSince1970: entry["time"] as? Double ?? 0)
                var title = comebackFormatter.string(from: time)
                if let app = entry["app"] as? String { title += "  ·  \(app) in front" }
                submenu.addItem(disabledItem(title))
            }
            submenu.addItem(.separator())
            submenu.addItem(actionItem("Clear History", #selector(clearHistory)))
            historyItem.submenu = submenu
            menu.addItem(historyItem)
        }

        menu.addItem(.separator())
        if !accessReady {
            menu.addItem(actionItem("Set Up Password-Free Switching…", #selector(setUpAccess)))
        }
        let loginItem = actionItem("Open at Login", #selector(toggleOpenAtLogin))
        loginItem.state = FileManager.default.fileExists(atPath: launchAgentURL.path) ? .on : .off
        menu.addItem(loginItem)
        menu.addItem(NSMenuItem(title: "Quit AWDL Toggle", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func actionItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleAWDL() {
        let turnOn = awdlIsUp() == false
        guard ensureAccess() else { return }
        if turnOn { keepOff = false }
        let result = setAWDL(up: turnOn)
        if result.status == 0 {
            lastKnownUp = turnOn
            lastError = nil
        } else {
            lastError = result.summary
            showAlert("Could not turn AWDL \(turnOn ? "on" : "off")", result.summary)
        }
        updateIcon()
    }

    @objc private func toggleKeepOff() {
        if !keepOff {
            guard ensureAccess() else { return }
        }
        keepOff.toggle()
        tick()
    }

    @objc private func setUpAccess() {
        _ = ensureAccess()
    }

    @objc private func clearHistory() {
        comebacks = []
    }

    @objc private func toggleOpenAtLogin() {
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: launchAgentURL.path) {
                try fileManager.removeItem(at: launchAgentURL)
            } else {
                let plist: [String: Any] = [
                    "Label": bundleID,
                    "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
                    "RunAtLoad": true,
                ]
                try fileManager.createDirectory(at: launchAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: launchAgentURL)
            }
        } catch {
            showAlert("Could not change Open at Login", error.localizedDescription)
        }
    }

    private func ensureAccess() -> Bool {
        if accessReady { return true }
        accessReady = hasPasswordFreeAccess()
        if accessReady { return true }
        NSApp.activate()
        switch installPasswordFreeAccess() {
        case .installed:
            accessReady = true
            lastError = nil
            return true
        case .cancelled:
            return false
        case .failed(let message):
            showAlert("Setup failed", message)
            return false
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

if CommandLine.arguments.contains("--status") {
    let state = awdlIsUp().map { $0 ? "on" : "off" } ?? "unknown"
    print("awdl0: \(state)")
    print("password-free switching: \(hasPasswordFreeAccess() ? "ready" : "not set up")")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
