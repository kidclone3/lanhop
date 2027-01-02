import SwiftUI

import Combine

struct Desk: Decodable {
    let Own: String
    let Rows: [[String]]
    let Monitors: [Display]?

    var machines: [String] { Rows.flatMap { $0 }.filter { !$0.isEmpty } }

    var displays: [Display] {
        if let monitors = Monitors, !monitors.isEmpty { return monitors }
        return Rows.enumerated().flatMap { y, row in
            row.enumerated().compactMap { x, name in
                name.isEmpty ? nil : Display(Machine: name, ID: name,
                    X: CGFloat(x * 16), Y: CGFloat(y * 10), W: 16, H: 10)
            }
        }
    }

    func color(_ machine: String) -> Color {
        if machine == Own { return Color(red: 0.08, green: 0.36, blue: 0.82) }
        let colors: [Color] = [Color(red: 0, green: 0.48, blue: 0.49), .purple, .orange, .pink, .indigo]
        let index = machines.filter { $0 != Own }.firstIndex(of: machine) ?? 0
        return colors[index % colors.count]
    }
}

enum Helper {
    static func process(_ arguments: [String]) -> Process {
        let task = Process()
        task.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lanhop")
        task.arguments = arguments
        return task
    }

    static func run(_ arguments: String...) async throws -> Data {
        try await Task.detached {
            let task = process(arguments)
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            try task.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else {
                throw NSError(domain: "LanHop", code: Int(task.terminationStatus),
                    userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
            }
            return data
        }.value
    }
}

@MainActor
final class MenuModel: ObservableObject {
    @Published var desk: Desk?
    @Published var clipboard = false
    @Published var files = false
    @Published var busy = false
    @Published var error: String?
    @Published var editing = false
    @Published var reconnectMessage: String?
    private var editor: Process?

    private var observer: AnyCancellable?
    private var pending = false

    init() {
        observer = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.refresh() } }
        Task { await refresh() }
    }

    func refresh(reconnect: Bool = false) async {
        guard !busy else { pending = true; return }
        busy = true
        defer {
            busy = false
            if pending {
                pending = false
                Task { await refresh() }
            }
        }
        error = nil
        reconnectMessage = nil
        if reconnect, let receiver = Reconnect.configured() {
            if !receiver.connected() { reconnectMessage = "Reconnecting to Ubuntu…" }
            reconnectMessage = await receiver.retry()
        }
        do {
            let data = try await Helper.run("layout", "--json")
            let saved = try JSONDecoder().decode(Desk.self, from: data)
            desk = saved
            let dir = DisplaySync.directory
            if let monitors = saved.Monitors, !monitors.isEmpty {
                let current = try DisplaySync.update(monitors, own: saved.Own,
                    at: dir.appendingPathComponent("layout"), screens: DisplaySync.screens())
                let status = try? String(contentsOf: dir.appendingPathComponent("status"), encoding: .utf8)
                let connected = status.flatMap(DisplaySync.connected)
                let visible = current.filter { $0.Machine == saved.Own || connected?.contains($0.Machine) != false }
                desk = Desk(Own: saved.Own, Rows: saved.Rows, Monitors: visible)
            }
        } catch {
            desk = nil
            self.error = error.localizedDescription
        }
        do {
            clipboard = try await Helper.run("clipboard").starts(with: "on".utf8)
            files = try await Helper.run("files") == Data("on\n".utf8)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func set(_ name: String, _ enabled: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                _ = try await Helper.run(name, enabled ? "on" : "off")
                busy = false
                await refresh()
            } catch {
                busy = false
                self.error = error.localizedDescription
            }
        }
    }

    func stopEditor() {
        if let editor, editor.isRunning { editor.terminate() }
    }

    func edit() {
        if editing { stopEditor(); return }
        let task = Helper.process(["layout", "--edit"])
        // The editor prints its private browser URL on stdout.
        task.standardOutput = FileHandle.nullDevice
        task.terminationHandler = { process in
            Task { @MainActor in
                self.editing = false
                self.editor = nil
                await self.refresh()
                if process.terminationStatus != 0 && process.terminationReason == .exit {
                    self.error = self.error ?? "Couldn’t open the layout editor."
                }
            }
        }
        do {
            try task.run()
            editor = task
            editing = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct DeskMap: View {
    let desk: Desk
    @AppStorage("showSizes") var showSizes = true

    private func tile(_ d: Display, scale: CGFloat) -> some View {
        let color = desk.color(d.Machine)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return shape.fill(color.gradient)
            .overlay(shape.strokeBorder(.white.opacity(0.3)))
            .overlay {
                VStack(spacing: 2) {
                    Text(d.ID).font(.system(size: 12, weight: .semibold))
                    if showSizes && desk.Monitors != nil && d.H * scale > 44 {
                        Text(String(Int(d.W)) + "×" + String(Int(d.H))).font(.system(size: 10)).monospacedDigit()
                    }
                }
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.55).padding(4)
            }
    }

    var body: some View {
        let displays = desk.displays
        let bounds = displays.reduce(CGRect.null) { $0.union($1.rect) }
        VStack(spacing: 12) {
            GeometryReader { geo in
                let scale = min(geo.size.width / bounds.width, geo.size.height / bounds.height)
                ForEach(displays.indices, id: \.self) { i in
                    let d = displays[i]
                    tile(d, scale: scale)
                        .frame(width: max(1, d.W * scale - 3), height: max(1, d.H * scale - 3))
                        .position(x: geo.size.width / 2 + (d.rect.midX - bounds.midX) * scale,
                                  y: geo.size.height / 2 + (d.rect.midY - bounds.midY) * scale)
                        .help("\(d.Machine) · \(d.ID)")
                }
            }
            .frame(height: 214)
            .padding(12)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], alignment: .leading) {
                ForEach(desk.machines.filter { name in displays.contains { $0.Machine == name } }, id: \.self) { machine in
                    HStack(spacing: 6) {
                        Circle().fill(desk.color(machine)).frame(width: 9, height: 9)
                        Text(machine == desk.Own ? "This Mac" : machine).lineLimit(1).help(machine)
                    }.font(.callout)
                }
            }.frame(maxHeight: 80).clipped()
        }
    }
}

struct MenuContent: View {
    @ObservedObject var model: MenuModel
    @State private var settings = false
    @AppStorage("showSizes") var showSizes = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("LanHop", systemImage: "rectangle.connected.to.line.below")
                    .font(.title3.bold())
                Spacer()
                Button { settings.toggle() } label: {
                    Label(settings ? "Layout" : "Settings", systemImage: settings ? "display.2" : "gearshape")
                }
            }
            if settings {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(get: { model.clipboard }, set: { model.set("clipboard", $0) })) {
                        Text("Share clipboard").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Toggle(isOn: Binding(get: { model.files }, set: { model.set("files", $0) })) {
                        Text("Allow file transfers").frame(maxWidth: .infinity, alignment: .leading)
                    }.disabled(!model.clipboard)
                    Text("File transfers require clipboard sharing. Changes apply the next time you switch machines.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Toggle(isOn: $showSizes) {
                        Text("Show display sizes").frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(13).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .toggleStyle(.switch).disabled(model.busy)
            } else if let desk = model.desk, !desk.machines.isEmpty {
                DeskMap(desk: desk)
            } else if model.error == nil {
                Text(model.busy ? "Loading layout…" : "Open the editor to arrange your first desk.")
                    .foregroundStyle(.secondary)
            }
            if let message = model.reconnectMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = model.error {
                Text(error).foregroundStyle(.red).lineLimit(5).help(error)
            }
            Divider()
            HStack {
                Button(model.editing ? "Stop Editor" : "Edit Layout…") { model.edit() }
                    .buttonStyle(.borderedProminent)
                Button { Task { await model.refresh(reconnect: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                }.disabled(model.busy).help("Reload layout and reconnect Ubuntu if disconnected")
                    .accessibilityLabel("Reload and reconnect if disconnected")
                Spacer()
                Button("Quit Menu") { NSApp.terminate(nil) }
            }
        }
        .padding(16).frame(width: 384)
        .task { await model.refresh() }
    }
}

@main
struct LanHopMenu: App {
    private let model = MenuModel()
    var body: some Scene {
        MenuBarExtra("LanHop", systemImage: "display.2") {
            MenuContent(model: model)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.stopEditor()
                }
        }.menuBarExtraStyle(.window)
    }
}
