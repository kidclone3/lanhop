import Foundation

struct Reconnect {
    static let label = "com.github.rodrigogaraujo.lanhop"
    let peer: String
    let host: String

    static func configured() -> Reconnect? {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
        guard let data = try? Data(contentsOf: file),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let env = plist["EnvironmentVariables"] as? [String: String],
              let peer = env["LANHOP_HANDY_PEER"], !peer.isEmpty,
              let host = env["LANHOP_HANDY_SSH"], !host.isEmpty, !host.hasPrefix("-")
        else { return nil }
        return Reconnect(peer: peer, host: host)
    }

    func connected() -> Bool {
        let path = DisplaySync.directory.appendingPathComponent("status")
        guard let status = try? String(contentsOf: path, encoding: .utf8) else { return false }
        return DisplaySync.connected(in: status)?.contains(peer) == true
    }

    static func run(_ program: String, _ args: [String]) async -> Bool {
        await Task.detached {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: program)
            task.arguments = args
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return false }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                if task.isRunning { task.terminate() }
            }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }.value
    }

    func request() async -> Bool {
        await Self.run("/usr/bin/ssh", ["-T", "-oBatchMode=yes", "-oConnectTimeout=4",
            "-oStrictHostKeyChecking=yes", "-oClearAllForwardings=yes", host,
            "systemctl is-active --quiet lanhop-reconnect.path && touch /var/lib/lanhop-reconnect/request"])
    }

    func retry() async -> String {
        if connected() { return "Ubuntu is connected." }
        // Without -k, kickstart leaves a running sharing process alone.
        let started = await Self.run("/bin/launchctl", ["kickstart", "gui/\(getuid())/\(Self.label)"])
        guard started else { return "Couldn’t start LanHop sharing on this Mac." }
        if connected() { return "Ubuntu is connected." }
        let requested = await request()
        for _ in 0..<(requested ? 24 : 2) {
            if connected() { return "Ubuntu reconnected." }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if connected() { return "Ubuntu reconnected." }
        return requested ? "Ubuntu is still disconnected. LanHop will keep trying."
                         : "Couldn’t request a reconnect. Check Ubuntu’s SSH connection and reconnect service."
    }
}
