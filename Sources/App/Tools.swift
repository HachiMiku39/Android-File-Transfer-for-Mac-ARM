import AppKit
import SwiftUI
import Darwin

final class ToolRunner: ObservableObject {
    @Published var output = ""
    @Published var running = false
    @Published var adbDevices: [ToolDevice] = []
    @Published var fastbootDevices: [ToolDevice] = []
    @Published var adbSerial = ""
    @Published var fastbootSerial = ""
    private var process: Process?
    private var stopRequested = false
    static var directory: URL { Bundle.main.resourceURL!.appendingPathComponent("platform-tools") }
    static func executable(_ name: String) -> URL { directory.appendingPathComponent(name) }

    var selectedADBDevice: ToolDevice? { adbDevices.first { $0.serial == adbSerial } }
    var selectedFastbootDevice: ToolDevice? { fastbootDevices.first { $0.serial == fastbootSerial } }

    deinit { stop() }

    func run(_ name: String, _ args: [String], append: Bool = false, completion: ((String, Int32) -> Void)? = nil) {
        guard !running else { return }
        let p = Process(), pipe = Pipe()
        p.executableURL = Self.executable(name); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        // fastboot discovers filesystem helpers in the same directory.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Self.directory.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let header = "$ \(name) \(args.map(ArgumentParser.quote).joined(separator: " "))\n"
        if append && !output.isEmpty {
            output += (output.hasSuffix("\n") ? "\n" : "\n\n") + header
        } else {
            output = header
        }
        do { try p.run() } catch { output += error.localizedDescription + "\n"; return }
        stopRequested = false
        process = p; running = true
        DispatchQueue.global(qos: .userInitiated).async {
            var captured = Data()
            var decoder = UTF8StreamDecoder()
            while true {
                let data = pipe.fileHandleForReading.availableData
                if data.isEmpty { break }
                captured.append(data)
                if captured.count > 1_048_576 { captured.removeFirst(captured.count - 1_048_576) }
                let text = decoder.decode(data)
                if !text.isEmpty {
                    DispatchQueue.main.async {
                        self.output += text
                        if self.output.count > 1_048_576 { self.output = String(self.output.suffix(1_048_576)) }
                    }
                }
            }
            let tail = decoder.flush()
            p.waitUntilExit()
            let result = String(decoding: captured, as: UTF8.self), code = p.terminationStatus
            DispatchQueue.main.async {
                if !tail.isEmpty {
                    self.output += tail
                    if self.output.count > 1_048_576 { self.output = String(self.output.suffix(1_048_576)) }
                }
                let stopped = self.stopRequested
                self.running = false; self.process = nil
                let prefix = self.output.hasSuffix("\n") ? "" : "\n"
                self.output += prefix + L("[Exit code %@]", String(code)) + "\n"
                if !stopped { completion?(result, code) }
            }
        }
    }

    func stop() {
        guard let p = process, p.isRunning else { return }
        stopRequested = true
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if p.isRunning { kill(pid, SIGKILL) }
        }
    }

    func refresh() {
        run("adb", ["devices", "-l"], append: false) { text, code in
            self.adbDevices = code == 0 ? ArgumentParser.devices(text, fastboot: false) : []
            if !self.adbDevices.contains(where: { $0.serial == self.adbSerial }) {
                self.adbSerial = self.adbDevices.first(where: { $0.state == "device" })?.serial ?? self.adbDevices.first?.serial ?? ""
            }
            self.run("fastboot", ["devices"], append: true) { text, code in
                self.fastbootDevices = code == 0 ? ArgumentParser.devices(text, fastboot: true) : []
                if !self.fastbootDevices.contains(where: { $0.serial == self.fastbootSerial }) {
                    self.fastbootSerial = self.fastbootDevices.first?.serial ?? ""
                }
            }
        }
    }

    func interactiveShell() throws {
        guard !adbSerial.isEmpty else { throw CoreError.message(L("Select an ADB device first.")) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("aft-shell-\(UUID().uuidString).command")
        let cleanup = "rm -f -- " + ArgumentParser.quote(file.path)
        let script = "#!/bin/zsh\ntrap " + ArgumentParser.quote(cleanup) + " EXIT\n" +
            ArgumentParser.quote(Self.executable("adb").path) + " -s " + ArgumentParser.quote(adbSerial) + " shell\n"
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }
}

struct ToolsView: View {
    var isVisible: Bool = true
    @StateObject private var tools = ToolRunner()
    @ViewState private var shell = "getprop ro.product.model"
    @ViewState private var advanced = "getvar all"
    @ViewState private var useFastboot = true
    @ViewState private var partition = "boot"
    @ViewState private var image: URL?
    @ViewState private var error = ""
    @ViewState private var pending: (String, [String])?
    @ViewState private var confirmation = false
    @ViewState private var didInitialRefresh = false

    private func request(_ name: String, _ args: [String]) {
        do {
            let serial = name == "adb" ? tools.adbSerial : tools.fastbootSerial
            pending = (name, try ArgumentParser.targeted(serial: serial, arguments: args))
            confirmation = true
        } catch { self.error = error.localizedDescription }
    }

    private func runAdvanced() {
        do { request(useFastboot ? "fastboot" : "adb", try ArgumentParser.parse(advanced)) }
        catch { self.error = error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                L("Android Tools"),
                subtitle: L("Bundled official ADB / Fastboot 37.0.1 · Native arm64 · No additional ADB USB driver needed on macOS"),
                systemImage: "terminal.fill",
                tint: BrandPalette.indigo
            ) {
                HStack(spacing: 10) {
                    if tools.running {
                        ProgressView().controlSize(.small)
                    }
                    Button { tools.refresh() } label: {
                        Label(L("Refresh Devices"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(tools.running)

                    if tools.running {
                        Button(role: .destructive) { tools.stop() } label: {
                            Label(L("Stop Command"), systemImage: "stop.circle.fill")
                        }
                    }
                }
            }

            // ADB & Fastboot Side-by-Side / Stacked Cards
            HStack(alignment: .top, spacing: 14) {
                // ADB Shell Card
                SurfaceCard(
                    "ADB Shell",
                    systemImage: "chevron.left.forwardslash.chevron.right",
                    iconColor: BrandPalette.indigo,
                    trailing: {
                        if let dev = tools.selectedADBDevice {
                            DeviceStateBadge(state: dev.state)
                        }
                    }
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker(L("Device"), selection: $tools.adbSerial) {
                            Text(L("Select ADB Device")).tag("")
                            ForEach(tools.adbDevices) { Text($0.label).tag($0.serial) }
                        }

                        HStack(spacing: 8) {
                            TextField(L("Android shell command"), text: $shell)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.callout, design: .monospaced))
                                .onSubmit {
                                    if !shell.isEmpty && !tools.adbSerial.isEmpty { request("adb", ["shell", shell]) }
                                }
                            Button(L("Run Shell")) { request("adb", ["shell", shell]) }
                                .buttonStyle(.borderedProminent)
                                .disabled(shell.isEmpty || tools.adbSerial.isEmpty)
                            Button {
                                do { try tools.interactiveShell() } catch { self.error = error.localizedDescription }
                            } label: {
                                Label(L("Interactive Terminal"), systemImage: "apple.terminal")
                            }
                            .disabled(tools.adbSerial.isEmpty)
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            Button { request("adb", ["reboot"]) } label: {
                                Label(L("Reboot System"), systemImage: "restart").frame(maxWidth: .infinity)
                            }
                            Button { request("adb", ["reboot", "recovery"]) } label: {
                                Label(L("Reboot to Recovery"), systemImage: "wrench.and.screwdriver").frame(maxWidth: .infinity)
                            }
                            Button { request("adb", ["reboot", "bootloader"]) } label: {
                                Label(L("Reboot to Bootloader"), systemImage: "cpu").frame(maxWidth: .infinity)
                            }
                            Button { request("adb", ["reboot", "fastboot"]) } label: {
                                Label(L("Reboot to fastbootd"), systemImage: "bolt.horizontal").frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(tools.adbSerial.isEmpty)

                        Text(L("Enable Developer options → USB debugging, then authorize this Mac on your phone. unauthorized means authorization is pending."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(tools.running)

                // Fastboot / Flashing Card
                SurfaceCard(
                    L("Fastboot / Flashing"),
                    systemImage: "bolt.fill",
                    iconColor: BrandPalette.amber,
                    trailing: {
                        if let dev = tools.selectedFastbootDevice {
                            DeviceStateBadge(state: dev.state)
                        }
                    }
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker(L("Device"), selection: $tools.fastbootSerial) {
                            Text(L("Select Fastboot Device")).tag("")
                            ForEach(tools.fastbootDevices) { Text($0.label).tag($0.serial) }
                        }

                        HStack(spacing: 8) {
                            TextField(L("Partition, e.g. boot / init_boot"), text: $partition)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.callout, design: .monospaced))
                                .frame(minWidth: 140, maxWidth: 200)
                            Button {
                                let panel = NSOpenPanel(); panel.canChooseDirectories = false
                                if panel.runModal() == .OK { image = panel.url }
                            } label: {
                                Label(L("Choose Image…"), systemImage: "doc.badge.plus")
                            }
                            Text(image?.lastPathComponent ?? L("No image selected"))
                                .font(.caption)
                                .foregroundStyle(image == nil ? .secondary : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            Button { request("fastboot", ["getvar", "all"]) } label: {
                                Label(L("Read Device Info"), systemImage: "info.circle").frame(maxWidth: .infinity)
                            }
                            Button { if let image { request("fastboot", ["boot", image.path]) } } label: {
                                Label(L("Boot Image Temporarily"), systemImage: "play.circle").frame(maxWidth: .infinity)
                            }
                            .disabled(image == nil)
                            Button(role: .destructive) {
                                guard let image else { return }
                                guard !partition.isEmpty, partition.allSatisfy({ $0.isLetter || $0.isNumber || "_:-".contains($0) }), !partition.hasPrefix("-") else {
                                    error = L("Enter a valid partition name."); return
                                }
                                request("fastboot", ["flash", partition, image.path])
                            } label: {
                                Label(L("Flash Partition…"), systemImage: "flame").frame(maxWidth: .infinity)
                            }
                            .disabled(image == nil)
                            Button { request("fastboot", ["reboot"]) } label: {
                                Label(L("Reboot System"), systemImage: "restart").frame(maxWidth: .infinity)
                            }
                        }
                        .disabled(tools.fastbootSerial.isEmpty)

                        NoticeBanner(
                            text: L("Use an image made for this device; flashing usually requires an unlocked bootloader. Unlocking erases data. An incorrect image may prevent booting. The app does not automatically unlock or erase devices."),
                            systemImage: "exclamationmark.triangle.fill",
                            tint: BrandPalette.amber
                        )
                    }
                }
                .disabled(tools.running)
            }

            // Advanced Command Bar
            SurfaceCard(L("Advanced Command"), systemImage: "slider.horizontal.3", iconColor: BrandPalette.slate) {
                HStack(spacing: 10) {
                    Picker(L("Advanced Command"), selection: $useFastboot) {
                        Text("fastboot").tag(true)
                        Text("adb").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 170)

                    TextField(L("Subcommand; quotes supported, e.g. sideload '/path/update.zip'"), text: $advanced)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.callout, design: .monospaced))
                        .onSubmit { if !tools.running { runAdvanced() } }

                    Button(L("Run…")) { runAdvanced() }
                        .disabled(tools.running)
                }
            }

            // Console Output
            TerminalOutputBox(
                text: tools.output,
                placeholder: L("Command output appears here."),
                title: L("Console"),
                minHeight: 160,
                onCopy: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tools.output, forType: .string)
                },
                onClear: tools.running ? nil : { tools.output = "" }
            )
        }
        .padding(20)
        .onAppear {
            if isVisible && !didInitialRefresh {
                didInitialRefresh = true
                tools.refresh()
            }
        }
        .onChange(of: isVisible) { visible in
            if visible && !didInitialRefresh {
                didInitialRefresh = true
                tools.refresh()
            }
        }
        .alert(L("Confirm Device Command"), isPresented: $confirmation) {
            Button(L("Cancel"), role: .cancel) { pending = nil }
            Button(L("Run"), role: .destructive) { if let (name, args) = pending { tools.run(name, args) }; pending = nil }
        } message: {
            if let (name, args) = pending {
                Text(L("Target and full command:\n%@\n\nCommands may modify the device or erase data. Before flashing, verify the device model, partition, image and backups.", "\(name) \(args.map(ArgumentParser.quote).joined(separator: " "))"))
            }
        }
        .alert(L("Unable to Run"), isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            Button(L("OK")) { error = "" }
        } message: { Text(error) }
    }
}
