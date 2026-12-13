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
    @Published var lastScreenshotURL: URL?
    private let queue = DispatchQueue(label: "aft.device-control", qos: .userInitiated)
    private var timer: Timer?
    private var generation = UUID()
    private var capturePending = false
    var selectedDevice: ToolDevice? { devices.first { $0.serial == serial } }
    var ready: Bool { selectedDevice?.state == "device" }

    deinit { timer?.invalidate() }

    static func execute(_ arguments: [String]) throws -> Data {
        let process = Process(), pipe = Pipe()
        let errorURL = FileManager.default.temporaryDirectory.appendingPathComponent("aft-adb-error-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let errors = try FileHandle(forWritingTo: errorURL)
        defer { try? errors.close(); try? FileManager.default.removeItem(at: errorURL) }
        process.executableURL = ToolRunner.executable("adb"); process.arguments = arguments
        process.standardOutput = pipe; process.standardError = errors
        try process.run()
        let killWork = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        let timeout = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 1, execute: killWork)
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        var result = Data(), tooLarge = false
        while true {
            let part = pipe.fileHandleForReading.availableData
            if part.isEmpty { break }
            if result.count + part.count <= 32 * 1024 * 1024 { result.append(part) }
            else if !tooLarge { tooLarge = true; process.terminate() }
        }
        process.waitUntilExit(); timeout.cancel(); killWork.cancel()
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
                        self.serial = self.devices.first(where: { $0.state == "device" })?.serial ?? self.devices.first?.serial ?? ""
                    }
                    self.status = self.ready ? L("Ready") : L("Connect a device and authorize USB debugging.")
                case .failure(let error): self.status = error.localizedDescription
                }
            }
        }
    }

    func saveScreenshot(to destination: URL) {
        guard ready, !busy else { return }
        busy = true; lastScreenshotURL = nil; captureStatus = L("Saving screenshot…")
        let target = serial
        queue.async {
            let result = Result { () throws -> (Int, Int) in
                let data = try Self.execute(["-s", target, "exec-out", "screencap", "-p"])
                return try NativeCapture.savePNG(data, to: destination)
            }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let size):
                    self.lastScreenshotURL = destination
                    self.captureStatus = L("Screenshot saved: %@ × %@ pixels · %@", String(size.0), String(size.1), destination.path)
                case .failure(let error):
                    self.captureStatus = error.localizedDescription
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

    @discardableResult
    func enter(_ text: String) -> Bool {
        do {
            send(try DeviceInput.text(text))
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }
}

struct DeviceControlView: View {
    @StateObject private var controller = DeviceController()
    @StateObject private var mirror = ScreenMirrorRunner()
    @ViewState private var targetFPS = 60
    @ViewState private var showMirrorLog = false
    @ViewState private var text = ""
    @ViewState private var gestureDimensions: (Int, Int)?
    @ViewState private var gestureStart: Date?

    private var headerPill: (text: String, color: Color, pulse: Bool) {
        if mirror.isRecording { return (L("Recording"), BrandPalette.coral, true) }
        if mirror.exporting { return (L("Exporting %@ FPS…", String(mirror.activeFPS)), BrandPalette.amber, true) }
        if mirror.running { return (L("Smooth Mirroring"), BrandPalette.emerald, true) }
        if controller.active { return (L("Preview running"), BrandPalette.emerald, true) }
        if controller.ready { return (L("Ready"), BrandPalette.emerald, false) }
        return (L("Not Connected"), .secondary, false)
    }

    private func submitText() {
        guard !text.isEmpty else { return }
        if controller.enter(text) { text = "" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                L("Device Control"),
                subtitle: controller.status.isEmpty ? L("Connect a device and authorize USB debugging.") : controller.status,
                systemImage: "iphone.radiowaves.left.and.right",
                tint: .teal
            ) {
                HStack(spacing: 10) {
                    let pill = headerPill
                    StatusPill(text: pill.text, color: pill.color, pulse: pill.pulse)
                    Button { controller.refresh() } label: {
                        Label(L("Refresh Devices"), systemImage: "arrow.clockwise")
                    }
                    .disabled(controller.busy || mirror.running || mirror.exporting)
                }
            }

            // Smooth Mirroring & Capture Card
            SurfaceCard(
                L("Smooth Mirroring"),
                systemImage: "play.rectangle.fill",
                iconColor: .teal,
                trailing: {
                    HStack(spacing: 8) {
                        Picker(L("Device"), selection: $controller.serial) {
                            Text(L("Select ADB Device")).tag("")
                            ForEach(controller.devices) { Text($0.label).tag($0.serial) }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 320)
                        .disabled(controller.active || controller.busy || mirror.running || mirror.exporting)

                        if let dev = controller.selectedDevice {
                            DeviceStateBadge(state: dev.state)
                        }
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Picker(L("Target Frame Rate"), selection: $targetFPS) {
                            Text("60 FPS").tag(60)
                            Text(L("30 FPS (recommended for USB 2)")).tag(30)
                            Text(L("120 FPS (experimental, select devices)")).tag(120)
                        }
                        .frame(maxWidth: 370)
                        .disabled(mirror.running || mirror.exporting)

                        Button {
                            controller.stop()
                            mirror.start(serial: controller.serial, fps: targetFPS)
                        } label: {
                            Label(L("Open Control Window"), systemImage: "macwindow.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!controller.ready || controller.busy || mirror.running || mirror.exporting)

                        if mirror.running {
                            Button(role: .destructive) {
                                mirror.stop()
                            } label: {
                                Label(
                                    mirror.isRecording ? L("Stop and Save Recording") : L("Stop Mirroring"),
                                    systemImage: "stop.circle.fill"
                                )
                            }
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            let panel = NSSavePanel()
                            panel.allowedContentTypes = [.png]
                            panel.nameFieldStringValue = "Android-" + CaptureFiles.timestamp + ".png"
                            if panel.runModal() == .OK, let url = panel.url { controller.saveScreenshot(to: url) }
                        } label: {
                            Label(L("Save Screenshot…"), systemImage: "camera")
                        }
                        .disabled(!controller.ready || controller.busy)

                        Button {
                            let panel = NSSavePanel()
                            panel.allowedContentTypes = [.mpeg4Movie]
                            panel.nameFieldStringValue = "Android-" + CaptureFiles.timestamp + ".mp4"
                            if panel.runModal() == .OK, let url = panel.url {
                                controller.stop()
                                mirror.start(serial: controller.serial, fps: targetFPS, recordingTo: url)
                            }
                        } label: {
                            Label(L("Start Recording…"), systemImage: "record.circle")
                        }
                        .disabled(!controller.ready || controller.busy || mirror.running || mirror.exporting)

                        if mirror.isRecording {
                            StatusPill(text: L("Recording"), color: BrandPalette.coral, pulse: true)
                        }
                        if mirror.exporting {
                            HStack(spacing: 8) {
                                ProgressView(value: mirror.exportProgress).frame(width: 130)
                                Text(L("Exporting %@ FPS…", String(mirror.activeFPS)))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    Text(L("Low-latency video in a separate window. Click and drag to control; right-click for Back, middle-click for Home. Default 60 FPS, optional 30 FPS or experimental 120 FPS; actual rate depends on the device and content. Audio and automatic clipboard sync are off."))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(L("Screenshots use the phone's original resolution. Silent MP4 recordings use the selected output FPS; missing source frames are repeated. Video size is limited to 1920 pixels on the longest edge; orientation is locked at start."))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if targetFPS == 120 {
                        NoticeBanner(
                            text: L("Experimental: 120 FPS requires a compatible display and encoder. Frame rate may be lower, and power use or heat may increase. Choose 60 or 30 FPS if unstable."),
                            systemImage: "exclamationmark.triangle.fill",
                            tint: BrandPalette.amber
                        )
                    }

                    if !mirror.output.isEmpty {
                        DisclosureGroup(L("Mirroring Log"), isExpanded: $showMirrorLog) {
                            TerminalOutputBox(
                                text: mirror.output,
                                placeholder: "",
                                title: L("Mirroring Log"),
                                minHeight: 110,
                                onCopy: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(mirror.output, forType: .string)
                                },
                                onClear: mirror.running ? nil : { mirror.output = "" }
                            )
                            .frame(height: 120)
                            .padding(.top, 6)
                        }
                        .font(.caption.weight(.medium))
                    }
                }
            }

            // Capture / Recording Result Banners
            if !controller.captureStatus.isEmpty {
                resultBanner(
                    text: controller.captureStatus,
                    url: controller.lastScreenshotURL,
                    icon: "photo.badge.checkmark",
                    tint: BrandPalette.emerald
                )
            }
            if !mirror.recordingStatus.isEmpty {
                resultBanner(
                    text: mirror.recordingStatus,
                    url: mirror.lastSavedURL,
                    icon: mirror.isRecording ? "record.circle" : "film",
                    tint: mirror.isRecording ? BrandPalette.coral : BrandPalette.indigo
                )
            }

            // In-App Preview Stage + Remote Control Deck
            HStack(alignment: .top, spacing: 14) {
                // Screen Preview Stage
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                        Text(L("In-App Screenshot Preview"))
                            .font(.subheadline.weight(.semibold))
                        if controller.pixelWidth > 0 && controller.pixelHeight > 0 {
                            StatusPill(
                                text: "\(controller.pixelWidth) × \(controller.pixelHeight)",
                                color: .teal
                            )
                        }
                        Spacer()
                        Button {
                            if controller.active { controller.stop() } else { controller.start() }
                        } label: {
                            Label(
                                controller.active ? L("Stop Preview") : L("Start Preview"),
                                systemImage: controller.active ? "stop.fill" : "play.fill"
                            )
                        }
                        .controlSize(.small)
                        .disabled(!controller.ready || controller.busy || mirror.running)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(nsColor: .controlBackgroundColor))

                    Divider()

                    GeometryReader { geometry in
                        if let image = controller.image, controller.pixelWidth > 0, controller.pixelHeight > 0 {
                            let pad: CGFloat = 14
                            let availW = max(1, geometry.size.width - pad * 2)
                            let availH = max(1, geometry.size.height - pad * 2)
                            let ratio = min(availW / CGFloat(controller.pixelWidth), availH / CGFloat(controller.pixelHeight))
                            let size = CGSize(width: CGFloat(controller.pixelWidth) * ratio, height: CGFloat(controller.pixelHeight) * ratio)
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: size.width, height: size.height)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                        .onChanged { value in
                                            if gestureDimensions == nil {
                                                gestureDimensions = (controller.pixelWidth, controller.pixelHeight)
                                                gestureStart = value.time
                                            }
                                        }
                                        .onEnded { value in
                                            defer { gestureDimensions = nil; gestureStart = nil }
                                            guard let dimensions = gestureDimensions,
                                                  dimensions.0 == controller.pixelWidth,
                                                  dimensions.1 == controller.pixelHeight,
                                                  let from = DeviceInput.point(x: value.startLocation.x, y: value.startLocation.y, viewWidth: size.width, viewHeight: size.height, pixelsWide: dimensions.0, pixelsHigh: dimensions.1),
                                                  let to = DeviceInput.point(x: value.location.x, y: value.location.y, viewWidth: size.width, viewHeight: size.height, pixelsWide: dimensions.0, pixelsHigh: dimensions.1) else { return }
                                            controller.send(DeviceInput.gesture(from: from, to: to, duration: value.time.timeIntervalSince(gestureStart ?? value.time), moved: hypot(value.translation.width, value.translation.height) > 6))
                                        }
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color.white.opacity(0.06))
                                        .frame(width: 76, height: 76)
                                    if controller.active {
                                        ProgressView().controlSize(.regular)
                                    } else {
                                        Image(systemName: "iphone")
                                            .font(.system(size: 32, weight: .light))
                                            .foregroundStyle(.white.opacity(0.55))
                                    }
                                }
                                Text(controller.active ? L("Waiting for first frame…") : L("Start preview to control your device."))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.75))
                                Text(L("Periodic ADB screenshots, not real-time video. Click to tap, drag to swipe, or hold to long-press. Enable and authorize USB debugging first."))
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.45))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 320)
                            }
                            .padding(20)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .background(BrandPalette.stageBackground)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 1)
                )

                // Remote Control Deck
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        SurfaceCard(L("Navigation"), systemImage: "square.grid.3x1.below.line.grid.1x2", iconColor: .teal) {
                            HStack(spacing: 8) {
                                navKey(L("Back"), "chevron.backward", 4)
                                navKey(L("Home"), "house", 3)
                                navKey(L("Recent Apps"), "square.on.square", 187)
                            }
                        }

                        SurfaceCard(L("Hardware Keys"), systemImage: "iphone.side.button.arrow.left", iconColor: BrandPalette.indigo) {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                deckKey(L("Volume Up"), "speaker.plus", 24)
                                deckKey(L("Volume Down"), "speaker.minus", 25)
                                deckKey(L("Wake Screen"), "sun.max", 224)
                                deckKey(L("Power Button"), "power", 26)
                            }
                        }

                        SurfaceCard(L("D-Pad & Keyboard"), systemImage: "dpad", iconColor: BrandPalette.amber) {
                            VStack(spacing: 8) {
                                HStack {
                                    Spacer()
                                    iconKey("arrow.up", 19)
                                    Spacer()
                                }
                                HStack(spacing: 8) {
                                    Spacer()
                                    iconKey("arrow.left", 21)
                                    Button { controller.key(66) } label: {
                                        Label(L("Enter"), systemImage: "return")
                                            .frame(minWidth: 74)
                                    }
                                    iconKey("arrow.right", 22)
                                    Spacer()
                                }
                                HStack {
                                    Spacer()
                                    iconKey("arrow.down", 20)
                                    Spacer()
                                }
                                Divider()
                                HStack {
                                    deckKey(L("Delete"), "delete.left", 67)
                                }
                            }
                        }

                        SurfaceCard(L("Text Input"), systemImage: "keyboard", iconColor: .accentColor) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    TextField(L("Text to type (ASCII)"), text: $text)
                                        .textFieldStyle(.roundedBorder)
                                        .onSubmit { submitText() }
                                    Button(L("Send Text")) { submitText() }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(text.isEmpty)
                                }
                                Text(L("For non-ASCII text, use the phone keyboard. Some devices require a separate USB debugging security setting for input."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .frame(width: 310)
                .disabled(!controller.active || controller.busy)
            }
        }
        .padding(20)
        .onAppear { controller.refresh() }
        .onDisappear {
            controller.stop()
            mirror.stop()
            gestureDimensions = nil
            gestureStart = nil
        }
    }

    private func navKey(_ title: String, _ icon: String, _ code: Int) -> some View {
        Button { controller.key(code) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.callout.weight(.semibold))
                Text(title)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
        }
    }

    private func deckKey(_ title: String, _ icon: String, _ code: Int) -> some View {
        Button { controller.key(code) } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
        }
    }

    private func iconKey(_ icon: String, _ code: Int) -> some View {
        Button { controller.key(code) } label: {
            Image(systemName: icon)
                .frame(width: 28, height: 22)
        }
    }

    private func resultBanner(text: String, url: URL?, icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .textSelection(.enabled)
                .lineLimit(2)
            Spacer(minLength: 8)
            if let url, FileManager.default.fileExists(atPath: url.path) {
                Button(L("Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        )
    }
}
