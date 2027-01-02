import AppKit

struct Display: Codable, Equatable {
    let Machine, ID: String
    let X, Y, W, H: CGFloat
    var NativeX: CGFloat = 0
    var NativeY: CGFloat = 0
    var rect: CGRect { CGRect(x: X, y: Y, width: W, height: H) }
    var native: CGRect { CGRect(x: NativeX, y: NativeY, width: W, height: H) }
}

enum DisplaySync {
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("lanhop")

    static func connected(in status: String) -> Set<String>? {
        let lines = status.split(separator: "\n")
        guard lines.first == "state=waiting" || lines.first == "state=sharing" else { return nil }
        return Set(lines.filter { $0.hasPrefix("machine=") }.map { String($0.dropFirst(8)) })
    }

    static func screens() -> [(rect: CGRect, builtin: Bool)] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  CGDisplayIsInMirrorSet(id) == 0 || CGDisplayMirrorsDisplay(id) == 0 else { return nil }
            return (CGDisplayBounds(id), CGDisplayIsBuiltin(id) != 0)
        }
    }

    static func aligned(_ saved: [Display], own: String,
                        screens: [(rect: CGRect, builtin: Bool)]) throws -> [Display] {
        func before(_ a: CGRect, _ b: CGRect) -> Bool {
            a.minY == b.minY ? a.minX < b.minX : a.minY < b.minY
        }
        let local = saved.filter { $0.Machine == own }.sorted { before($0.native, $1.native) }
        let live = screens.sorted { before($0.rect, $1.rect) }
        guard !local.isEmpty, !live.isEmpty, local.map(\.native) != live.map(\.rect) else { return saved }

        // Pin the external display row when opening or closing a laptop lid.
        func laptop(_ d: Display) -> Bool { d.ID.lowercased().hasPrefix("macbook") }
        let anchor = local.first(where: { !laptop($0) }) ?? local[0]
        let origin = live.first(where: { !$0.builtin })?.rect ?? live[0].rect
        let peers = saved.filter { $0.Machine != own }
        var desktop = CGRect.null
        var available = local
        var result = [Display]()
        for screen in live {
            let r = screen.rect
            let id: String
            if let i = available.firstIndex(where: { laptop($0) == screen.builtin && $0.native.size == r.size })
                ?? available.firstIndex(where: { laptop($0) == screen.builtin }) {
                id = available.remove(at: i).ID
            } else {
                var n = 1
                while (local + result).contains(where: { $0.ID == "Mac-\(n)" }) { n += 1 }
                id = screen.builtin ? "MacBook" : "Mac-\(n)"
            }
            let d = Display(Machine: own, ID: id, X: anchor.X + r.minX - origin.minX,
                            Y: anchor.Y + r.minY - origin.minY, W: r.width, H: r.height,
                            NativeX: r.minX, NativeY: r.minY)
            desktop = desktop.union(r)
            guard peers.count + live.count <= 64, desktop.width <= 65535, desktop.height <= 65535,
                  [d.X, d.Y, d.NativeX, d.NativeY].allSatisfy({ abs($0) <= 1_000_000 }),
                  r.width >= 2, r.height >= 2, r.width <= 32768, r.height <= 32768,
                  !(peers + result).contains(where: { !$0.rect.intersection(d.rect).isEmpty }) else {
                throw NSError(domain: "LanHop", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Cannot fit the active displays. Use Edit Layout to arrange the desk."])
            }
            result.append(d)
        }
        return result + peers
    }

    static func update(_ saved: [Display], own: String, at url: URL,
                       screens: [(rect: CGRect, builtin: Bool)]) throws -> [Display] {
        let next = try aligned(saved, own: own, screens: screens)
        guard next != saved else { return saved }
        let original = try String(contentsOf: url, encoding: .utf8)
        var lines = original.components(separatedBy: "\n")
        let prefix = "#@monitors "
        guard let i = lines.firstIndex(where: { $0.hasPrefix(prefix) }),
              try JSONDecoder().decode([Display].self, from: Data(lines[i].dropFirst(prefix.count).utf8)) == saved
        else { return saved }
        lines[i] = prefix + String(decoding: try JSONEncoder().encode(next), as: UTF8.self)
        try original.write(to: url.appendingPathExtension("before-display-sync"), atomically: true, encoding: .utf8)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return next
    }
}
