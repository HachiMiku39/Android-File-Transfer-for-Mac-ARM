import AppKit
import SwiftUI
import Darwin
import UniformTypeIdentifiers

// Capture stays in memory. Every command is explicitly scoped to the selected serial.
final class DeviceController: ObservableObject {
    @Published var devices: [ToolDevice] = []
    @Published var serial = ""
    @Published var image: NSImage?
    @Published var pixelWidth = 0
    @Published var pixelHeight = 0
    @Published var active = false
    @Published var busy = false
    @Published var status = ""
    @Published var captureStatus = ""
    private let queue = DispatchQueue(label: "aft.device-control", qos: .userInitiated)
    private var timer: Timer?
    private var generation = UUID()
    private var capturePending = false
    var ready: Bool { devices.contains { $0.serial == serial && $0.state == "device" } }

    static func execute(_ arguments: [String]) throws -> Data {
        let process = Process(), pipe = Pipe()
        let errorURL = FileManager.default.temporaryDirectory.appendingPathComponent("aft-adb-error-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let errors = try FileHandle(forWritingTo: errorURL)
        defer { try? errors.close(); try? FileManager.default.removeItem(at: errorURL) }
        process.executableURL = ToolRunner.executable("adb"); process.arguments = arguments
        process.standardOutput = pipe; process.standardError = errors
        try process.run()
        let timeout = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        var result = Data(), tooLarge = false
        while true {
            let part = pipe.fileHandleForReading.availableData
            if part.isEmpty { break }
            if result.count + part.count <= 32 * 1024 * 1024 { result.append(part) }
            else { tooLarge = true; process.terminate() }
        }
        process.waitUntilExit(); timeout.cancel()
        guard !tooLarge else { throw CoreError.message(L("Screen image exceeds the size limit.")) }
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            throw CoreError.message(message.isEmpty ? L("ADB did not respond. Check the connection and USB debugging authorization.") : String(message.prefix(4000)))
        }
        return result
    }
    func refresh() {
        stop(); guard !busy else { return }; busy = true
        queue.async {
            let result = Result { try Self.execute(["devices", "-l"]) }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let data):
                    self.devices = ArgumentParser.devices(String(decoding: data, as: UTF8.self), fastboot: false)
                    if !self.devices.contains(where: { $0.serial == self.serial && $0.state == "device" }) {
                        self.serial = self.devices.first(where: { $0.state == "device" })?.serial ?? ""
                    }
                    self.status = self.ready ? L("Ready") : L("Connect a device and authorize USB debugging.")
                case .failure(let error): self.status = error.localizedDescription
                }
            }
        }
    }
    func saveScreenshot(to destination: URL) {
        guard ready, !busy else { return }
        busy = true; captureStatus = L("Saving screenshot…")
        let target = serial
        queue.async {
            let result = Result { () throws -> (Int, Int) in
                let data = try Self.execute(["-s", target, "exec-out", "screencap", "-p"])
                return try NativeCapture.savePNG(data, to: destination)
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let size): self.captureStatus = L("Screenshot saved: %@ × %@ pixels · %@", String(size.0), String(size.1), destination.path)
                case .failure(let error): self.captureStatus = error.localizedDescription
                }
            }
        }
    }
    func start() {
        guard ready, !active, !busy else { return }
        generation = UUID(); active = true; status = L("Preview running")
        capture()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.capture() }
    }
    func stop() {
        timer?.invalidate(); timer = nil; active = false; generation = UUID()
        image = nil; pixelWidth = 0; pixelHeight = 0; status = ready ? L("Ready") : ""
    }
    private func capture() {
        guard active, !capturePending, !busy else { return }
        capturePending = true
        let token = generation, target = serial
        queue.async {
            let result = Result { try Self.execute(["-s", target, "exec-out", "screencap", "-p"]) }
            DispatchQueue.main.async {
                self.capturePending = false
                guard self.active, self.generation == token else { return }
                switch result {
                case .success(let data):
                    guard let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
                        self.stop(); self.status = L("Unable to capture the screen. Protected content may be hidden."); return
                    }
                    let image = NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
                    image.addRepresentation(bitmap)
                    self.pixelWidth = bitmap.pixelsWide; self.pixelHeight = bitmap.pixelsHigh; self.image = image
                    self.status = L("Preview running")
                case .failure(let error): self.stop(); self.status = error.localizedDescription
                }
            }
        }
    }
    func send(_ command: String) {
        guard active, ready, !busy else { return }
        busy = true
        let token = generation, target = serial
        queue.async {
            let result = Result { try Self.execute(["-s", target, "shell", command]) }
            DispatchQueue.main.async {
                self.busy = false
                guard self.active, token == self.generation else { return }
                if case .failure(let error) = result { self.status = error.localizedDescription }
                else { self.capture() }
            }
        }
    }
    func key(_ code: Int) { if let command = DeviceInput.key(code) { send(command) } }
    func enter(_ text: String) { do { send(try DeviceInput.text(text)) } catch { status = error.localizedDescription } }
}

struct DeviceControlView: View {
    @StateObject private var controller = DeviceController()
    @StateObject private var mirror = ScreenMirrorRunner()
    @ViewState private var targetFPS = 60
    @ViewState private var showMirrorLog = false
    @ViewState private var text = ""
    @ViewState private var gestureDimensions: (Int, Int)?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Device Control")).font(.title2.bold())
                Spacer()
                Button(L("Refresh Devices")) { controller.refresh() }.disabled(controller.busy || mirror.running)
            }
            HStack {
                Picker(L("Device"), selection: $controller.serial) {
                    Text(L("Select ADB Device")).tag("")
                    ForEach(controller.devices) { Text($0.label).tag($0.serial) }
                }.disabled(controller.active || controller.busy || mirror.running || mirror.exporting)
                Button(controller.active ? L("Stop Preview") : L("Start Preview")) {
                    if controller.active { controller.stop() } else { controller.start() }
                }.disabled(!controller.ready || controller.busy || mirror.running)
            }
            GroupBox(L("Smooth Mirroring")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker(L("Target Frame Rate"), selection: $targetFPS) {
                            Text("60 FPS").tag(60)
                            Text(L("30 FPS (recommended for USB 2)")).tag(30)
                            Text(L("120 FPS (experimental, select devices)")).tag(120)
                        }.frame(maxWidth: 460).disabled(mirror.running || mirror.exporting)
                        Button(L("Open Control Window")) {
                            controller.stop(); mirror.start(serial: controller.serial, fps: targetFPS)
                        }.disabled(!controller.ready || controller.busy || mirror.running || mirror.exporting)
                        Button(mirror.isRecording ? L("Stop and Save Recording") : L("Stop Mirroring")) { mirror.stop() }.disabled(!mirror.running)
                        Spacer()
                    }
                    HStack {
                        Button(L("Save Screenshot…")) {
                            let panel = NSSavePanel(); panel.allowedContentTypes = [.png]
                            panel.nameFieldStringValue = "Android-" + CaptureFiles.timestamp + ".png"
                            if panel.runModal() == .OK, let url = panel.url { controller.saveScreenshot(to: url) }
                        }.disabled(!controller.ready || controller.busy)
                        Button(L("Start Recording…")) {
                            let panel = NSSavePanel(); panel.allowedContentTypes = [.mpeg4Movie]
                            panel.nameFieldStringValue = "Android-" + CaptureFiles.timestamp + ".mp4"
                            if panel.runModal() == .OK, let url = panel.url {
                                controller.stop(); mirror.start(serial: controller.serial, fps: targetFPS, recordingTo: url)
                            }
                        }.disabled(!controller.ready || controller.busy || mirror.running || mirror.exporting)
                        if mirror.isRecording { Label(L("Recording"), systemImage: "record.circle").foregroundStyle(.red) }
                        if mirror.exporting { ProgressView(value: mirror.exportProgress).frame(width: 120); Text(L("Exporting %@ FPS…", String(targetFPS))).font(.caption) }
                        Spacer()
                    }
                    Text(L("Screenshots use the phone's original resolution. Silent MP4 recordings use the selected output FPS; missing source frames are repeated. Video size is limited to 1920 pixels on the longest edge; orientation is locked at start."))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(L("Low-latency video in a separate window. Click and drag to control; right-click for Back, middle-click for Home. Default 60 FPS, optional 30 FPS or experimental 120 FPS; actual rate depends on the device and content. Audio and automatic clipboard sync are off."))
                        .font(.caption).foregroundStyle(.secondary)
                    if targetFPS == 120 {
                        Text(L("Experimental: 120 FPS requires a compatible display and encoder. Frame rate may be lower, and power use or heat may increase. Choose 60 or 30 FPS if unstable."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if !mirror.output.isEmpty {
                        DisclosureGroup(L("Mirroring Log"), isExpanded: $showMirrorLog) {
                            ScrollView { Text(mirror.output).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 90)
                        }
                    }
                }.padding(6)
            }
            Text(L("Periodic ADB screenshots, not real-time video. Click to tap, drag to swipe, or hold to long-press. Enable and authorize USB debugging first."))
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                GeometryReader { geometry in
                    if let image = controller.image {
                        let ratio = min(geometry.size.width / CGFloat(controller.pixelWidth), geometry.size.height / CGFloat(controller.pixelHeight))
                        let size = CGSize(width: CGFloat(controller.pixelWidth) * ratio, height: CGFloat(controller.pixelHeight) * ratio)
                        Image(nsImage: image).resizable().interpolation(.high).frame(width: size.width, height: size.height)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                .onChanged { value in
                                    if gestureDimensions == nil { gestureDimensions = (controller.pixelWidth, controller.pixelHeight); gestureStart = value.time }
                                }
                                .onEnded { value in
                                    defer { gestureDimensions = nil; gestureStart = nil }
                                    guard let dimensions = gestureDimensions, dimensions.0 == controller.pixelWidth, dimensions.1 == controller.pixelHeight,
                                          let from = DeviceInput.point(x: value.startLocation.x, y: value.startLocation.y, viewWidth: size.width, viewHeight: size.height, pixelsWide: dimensions.0, pixelsHigh: dimensions.1),
                                          let to = DeviceInput.point(x: value.location.x, y: value.location.y, viewWidth: size.width, viewHeight: size.height, pixelsWide: dimensions.0, pixelsHigh: dimensions.1) else { return }
                                    controller.send(DeviceInput.gesture(from: from, to: to, duration: value.time.timeIntervalSince(gestureStart ?? value.time), moved: hypot(value.translation.width, value.translation.height) > 6))
                                })
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 12) { Image(systemName: "iphone").font(.system(size: 60)); Text(controller.active ? L("Waiting for first frame…") : L("Start preview to control your device.")) }
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.background(Color.black.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8))
                ScrollView {
                  VStack(alignment: .leading, spacing: 12) {
                    key(L("Back"), "chevron.backward", 4)
                    key(L("Home"), "house", 3)
                    key(L("Recent Apps"), "square.on.square", 187)
                    Divider()
                    key(L("Volume Up"), "speaker.plus", 24)
                    key(L("Volume Down"), "speaker.minus", 25)
                    key(L("Wake Screen"), "sun.max", 224)
                    key(L("Power Button"), "power", 26)
                    Divider()
                    HStack { key("←", "arrow.left", 21); key("↑", "arrow.up", 19); key("↓", "arrow.down", 20); key("→", "arrow.right", 22) }.labelStyle(.iconOnly)
                    HStack { key(L("Enter"), "return", 66); key(L("Delete"), "delete.left", 67) }
                    TextField(L("Text to type (ASCII)"), text: $text).onSubmit { controller.enter(text) }
                    Button(L("Send Text")) { controller.enter(text) }.disabled(text.isEmpty)
                    Text(L("For non-ASCII text, use the phone keyboard. Some devices require a separate USB debugging security setting for input."))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                  }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 300).disabled(!controller.active || controller.busy)
            }
            if !controller.captureStatus.isEmpty { Text(controller.captureStatus).font(.caption).textSelection(.enabled).lineLimit(2) }
            if !mirror.recordingStatus.isEmpty { Text(mirror.recordingStatus).font(.caption).textSelection(.enabled).lineLimit(3) }
            Text(controller.status).font(.caption).textSelection(.enabled).lineLimit(3)
        }.padding(20).onAppear { controller.refresh() }.onDisappear { controller.stop(); mirror.stop(); gestureDimensions = nil; gestureStart = nil }
    }
    @ViewState private var gestureStart: Date?
    private func key(_ title: String, _ icon: String, _ code: Int) -> some View {
        Button { controller.key(code) } label: { Label(title, systemImage: icon) }
    }
}
