// swiftc DisplaySync.swift tests/DisplaySyncTests.swift -o /tmp/test-sync && /tmp/test-sync
import Foundation

@main
struct DisplaySyncTests {
    static func main() throws {
        let left = Display(Machine: "mac", ID: "Mac-1", X: 0, Y: 0, W: 1920, H: 1080,
                           NativeX: -1920, NativeY: -1080)
        let right = Display(Machine: "mac", ID: "Mac-2", X: 1920, Y: 0, W: 1920, H: 1080, NativeY: -1080)
        let laptop = Display(Machine: "mac", ID: "MacBook", X: 1920, Y: 1080, W: 1470, H: 956)
        let peer = Display(Machine: "linux", ID: "DP-1", X: 0, Y: -1080, W: 1920, H: 1080)
        let original = [left, right, laptop, peer]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let backup = file.appendingPathExtension("before-display-sync")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: backup) }
        let source = "linux mac\n# comment\n#@monitors " + String(decoding: try JSONEncoder().encode(original), as: UTF8.self) + "\n"
        try source.write(to: file, atomically: true, encoding: .utf8)
        let pair = [(right.rect, false), (left.rect, false)]
        let closed = try DisplaySync.update(original, own: "mac", at: file, screens: pair)
        assert(closed.map(\.native) == [left.rect, right.rect, peer.native])
        assert(closed.last == peer)
        let prior = try String(contentsOf: backup, encoding: .utf8)
        assert(prior == source)
        let updated = try String(contentsOf: file, encoding: .utf8)
        assert(updated.hasPrefix("linux mac\n# comment\n#@monitors "))
        let opened = try DisplaySync.aligned(closed, own: "mac", screens: [
            (laptop.native, true), (left.native, false), (right.native, false)])
        assert(opened == original)
        let unchanged = try DisplaySync.aligned(closed, own: "mac", screens: pair)
        assert(unchanged == closed)
        assert(DisplaySync.connected(in: "state=waiting\nleft=linux yesterday") == [])
        assert(DisplaySync.connected(in: "state=sharing\nmachine=linux\n") == ["linux"])
        do {
            _ = try DisplaySync.aligned(original, own: "mac", screens: [(left.rect, false), (left.rect, false)])
            fatalError("accepted overlapping monitors")
        } catch {}
        print("Display sync tests passed")
    }
}
