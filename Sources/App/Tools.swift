import AppKit
import SwiftUI

final class ToolRunner: ObservableObject {
    @Published var output = ""
    @Published var running = false
    @Published var adbDevices: [ToolDevice] = []
    @Published var fastbootDevices: [ToolDevice] = []
    @Published var adbSerial = ""
    @Published var fastbootSerial = ""
    private var process: Process?
    static var directory: URL { Bundle.main.resourceURL!.appendingPathComponent("platform-tools") }
    static func executable(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func run(_ name: String, _ args: [String], completion: ((String, Int32) -> Void)? = nil) {
        guard !running else { return }
        let p = Process(), pipe = Pipe()
        p.executableURL = Self.executable(name); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        // fastboot discovers filesystem helpers in the same directory.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Self.directory.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        output = "$ \(name) \(args.map(ArgumentParser.quote).joined(separator: " "))\n"
        do { try p.run() } catch { output += error.localizedDescription; return }
        process = p; running = true
        DispatchQueue.global(qos: .userInitiated).async {
            var captured = Data()
            while true {
                let data = pipe.fileHandleForReading.availableData
                if data.isEmpty { break }
                captured.append(data)
                if captured.count > 1_048_576 { captured.removeFirst(captured.count - 1_048_576) }
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async {
                    self.output += text
                    if self.output.count > 1_048_576 { self.output = String(self.output.suffix(1_048_576)) }
                }
            }
            p.waitUntilExit()
            let result = String(decoding: captured, as: UTF8.self), code = p.terminationStatus
            DispatchQueue.main.async {
                self.running = false; self.process = nil
                self.output += "\n" + L("[Exit code %@]", String(code)) + "\n"
                completion?(result, code)
            }
        }
    }
    func stop() { if let p = process, p.isRunning { p.terminate() } }
    func refresh() {
        run("adb", ["devices", "-l"]) { text, code in
            self.adbDevices = code == 0 ? ArgumentParser.devices(text, fastboot: false) : []
            if !self.adbDevices.contains(where: { $0.serial == self.adbSerial }) { self.adbSerial = self.adbDevices.first?.serial ?? "" }
            self.run("fastboot", ["devices"]) { text, code in
                self.fastbootDevices = code == 0 ? ArgumentParser.devices(text, fastboot: true) : []
                if !self.fastbootDevices.contains(where: { $0.serial == self.fastbootSerial }) { self.fastbootSerial = self.fastbootDevices.first?.serial ?? "" }
            }
        }
    }
    func interactiveShell() throws {
        guard !adbSerial.isEmpty else { throw CoreError.message(L("Select an ADB device first.")) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("aft-shell-\(UUID().uuidString).command")
        let script = "#!/bin/zsh\n" + ArgumentParser.quote(Self.executable("adb").path) + " -s " + ArgumentParser.quote(adbSerial) + " shell\nrm -- " + ArgumentParser.quote(file.path) + "\n"
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        NSWorkspace.shared.open(file)
    }
}

struct ToolsView: View {
    @StateObject private var tools = ToolRunner()
    @ViewState private var shell = "getprop ro.product.model"
    @ViewState private var advanced = "getvar all"
    @ViewState private var useFastboot = true
    @ViewState private var partition = "boot"
    @ViewState private var image: URL?
    @ViewState private var error = ""
    @ViewState private var pending: (String, [String])?
    @ViewState private var confirmation = false
    private func request(_ name: String, _ args: [String]) {
        do {
            let serial = name == "adb" ? tools.adbSerial : tools.fastbootSerial
            pending = (name, try ArgumentParser.targeted(serial: serial, arguments: args))
            confirmation = true
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Android Tools")).font(.title2.bold())
                Spacer()
                Button(L("Refresh Devices")) { tools.refresh() }.disabled(tools.running)
                Button(L("Stop Command")) { tools.stop() }.disabled(!tools.running)
            }
            Text(L("Bundled official ADB / Fastboot 37.0.1 · Native arm64 · No additional ADB USB driver needed on macOS"))
                .font(.callout).foregroundStyle(.secondary)
            GroupBox("ADB Shell") {
                VStack(alignment: .leading, spacing: 10) {
                    Picker(L("Device"), selection: $tools.adbSerial) {
                        Text(L("Select ADB Device")).tag("")
                        ForEach(tools.adbDevices) { Text($0.label).tag($0.serial) }
                    }
                    Text(L("Enable Developer options → USB debugging, then authorize this Mac on your phone. unauthorized means authorization is pending."))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        TextField(L("Android shell command"), text: $shell)
                        Button(L("Run Shell")) { request("adb", ["shell", shell]) }.disabled(shell.isEmpty || tools.adbSerial.isEmpty)
                        Button(L("Interactive Terminal")) { do { try tools.interactiveShell() } catch { self.error = error.localizedDescription } }
                            .disabled(tools.adbSerial.isEmpty)
                    }
                    HStack {
                        Button(L("Reboot System")) { request("adb", ["reboot"]) }
                        Button(L("Reboot to Recovery")) { request("adb", ["reboot", "recovery"]) }
                        Button(L("Reboot to Bootloader")) { request("adb", ["reboot", "bootloader"]) }
                        Button(L("Reboot to fastbootd")) { request("adb", ["reboot", "fastboot"]) }
                    }.disabled(tools.adbSerial.isEmpty)
                }.padding(6)
            }.disabled(tools.running)
            GroupBox(L("Fastboot / Flashing")) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker(L("Device"), selection: $tools.fastbootSerial) {
                        Text(L("Select Fastboot Device")).tag("")
                        ForEach(tools.fastbootDevices) { Text($0.label).tag($0.serial) }
                    }
                    HStack {
                        TextField(L("Partition, e.g. boot / init_boot"), text: $partition).frame(width: 280)
                        Button(L("Choose Image…")) {
                            let panel = NSOpenPanel(); panel.canChooseDirectories = false
                            if panel.runModal() == .OK { image = panel.url }
                        }
                        Text(image?.lastPathComponent ?? L("No image selected")).lineLimit(1)
                        Spacer()
                    }
                    HStack {
                        Button(L("Read Device Info")) { request("fastboot", ["getvar", "all"]) }
                        Button(L("Boot Image Temporarily")) { if let image { request("fastboot", ["boot", image.path]) } }
                            .disabled(image == nil)
                        Button(L("Flash Partition…")) {
                            guard let image else { return }
                            guard !partition.isEmpty, partition.allSatisfy({ $0.isLetter || $0.isNumber || "_:-".contains($0) }), !partition.hasPrefix("-") else {
                                error = L("Enter a valid partition name."); return
                            }
                            request("fastboot", ["flash", partition, image.path])
                        }.disabled(image == nil)
                        Button(L("Reboot System")) { request("fastboot", ["reboot"]) }
                    }.disabled(tools.fastbootSerial.isEmpty)
                    Text(L("Use an image made for this device; flashing usually requires an unlocked bootloader. Unlocking erases data. An incorrect image may prevent booting. The app does not automatically unlock or erase devices."))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(6)
            }.disabled(tools.running)
            HStack {
                Picker(L("Advanced Command"), selection: $useFastboot) { Text("fastboot").tag(true); Text("adb").tag(false) }.frame(width: 200)
                TextField(L("Subcommand; quotes supported, e.g. sideload '/path/update.zip'"), text: $advanced)
                Button(L("Run…")) {
                    do { request(useFastboot ? "fastboot" : "adb", try ArgumentParser.parse(advanced)) }
                    catch { self.error = error.localizedDescription }
                }.disabled(tools.running)
            }
            ScrollView {
                Text(tools.output.isEmpty ? L("Command output appears here.") : tools.output)
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.background(Color(nsColor: .textBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 8))
        }.padding(20)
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
