import AppKit
import SwiftUI
import Darwin

final class ScreenMirrorRunner: ObservableObject {
    @Published var running = false
    @Published var output = ""
    @Published var isRecording = false
    @Published var exporting = false
    @Published var exportProgress = 0.0
    @Published var recordingStatus = ""
    @Published var activeFPS = 60
    @Published var lastSavedURL: URL?
    var quitCompletion: ((Bool) -> Void)?
    private var recordingDestination: URL?
    private var recordingFolder: URL?
    private var recordingFPS = 60
    var hasPendingRecording: Bool { recordingDestination != nil || exporting }
    private var process: Process?
    private var stopRequested = false
    private var quitObserver: NSObjectProtocol?
    static var directory: URL { Bundle.main.resourceURL!.appendingPathComponent("scrcpy") }
    init() {
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() }
    }
    deinit {
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        if let process, process.isRunning { process.terminate() }
    }
    func start(serial: String, fps: Int, recordingTo destination: URL? = nil) {
        guard !running, !exporting else { return }
        if let destination, FileManager.default.fileExists(atPath: destination.path) {
            recordingStatus = L("Choose a new file name. The destination already exists."); return
        }
        let process = Process()
        var masterFD: Int32 = -1, slaveFD: Int32 = -1
        guard openpty(&masterFD, &slaveFD, nil, nil, nil) == 0 else { output = String(cString: strerror(errno)); return }
        let master = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        let slave = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        do { process.arguments = try MirrorConfiguration.arguments(serial: serial, fps: fps) }
        catch { try? master.close(); try? slave.close(); output = error.localizedDescription; return }
        if let destination {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aft-recording-\(UUID().uuidString)", isDirectory: true)
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
            catch { try? master.close(); try? slave.close(); recordingStatus = error.localizedDescription; return }
            recordingFolder = folder; recordingDestination = destination; recordingFPS = fps
            process.arguments! += ["--record", folder.appendingPathComponent("source.mp4").path, "--record-format=mp4", "--capture-orientation=@"]
        }
        process.arguments! += ["--window-title", L("Android Device") + " · \(fps) FPS"]
        process.executableURL = Self.directory.appendingPathComponent("scrcpy")
        // A terminal makes libc flush each log line, including live FPS samples.
        process.standardOutput = slave; process.standardError = slave
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["ADB"] = ToolRunner.executable("adb").path
        environment["SCRCPY_SERVER_PATH"] = Self.directory.appendingPathComponent("scrcpy-server").path
        environment["PATH"] = ToolRunner.directory.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        environment["TERM"] = "dumb"
        environment["NO_COLOR"] = "1"
        process.environment = environment
        output = L("Starting smooth mirroring…") + "\n"
        lastSavedURL = nil
        do { try process.run() } catch {
            try? master.close(); try? slave.close(); output = error.localizedDescription
            if let recordingFolder { try? FileManager.default.removeItem(at: recordingFolder) }
            recordingFolder = nil; recordingDestination = nil; return
        }
        try? slave.close()
        stopRequested = false
        self.process = process; running = true; isRecording = destination != nil; activeFPS = fps
        recordingStatus = destination == nil ? "" : L("Recording at a target of %@ FPS. Stop to export and save.", String(fps))
        if destination != nil { CaptureLifecycle.current = self }
        DispatchQueue.global(qos: .userInitiated).async {
            defer { try? master.close() }
            var bytes = [UInt8](repeating: 0, count: 8192)
            var decoder = UTF8StreamDecoder()
            while true {
                // Read available bytes immediately; a fixed-length Foundation read
                // may wait to fill its buffer. EIO means the PTY child has closed.
                let count = Darwin.read(masterFD, &bytes, bytes.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { break }
                let text = decoder.decode(Data(bytes.prefix(count))).replacingOccurrences(of: "\r", with: "")
                if !text.isEmpty {
                    DispatchQueue.main.async { self.output = String((self.output + text).suffix(16384)) }
                }
            }
            let tail = decoder.flush().replacingOccurrences(of: "\r", with: "")
            process.waitUntilExit()
            let code = process.terminationStatus
            DispatchQueue.main.async {
                if !tail.isEmpty { self.output = String((self.output + tail).suffix(16384)) }
                self.running = false; self.process = nil; self.isRecording = false
                let suffix = self.output.hasSuffix("\n") ? "" : "\n"
                self.output += suffix + (self.stopRequested ? L("Mirroring stopped.") : L("[Exit code %@]", String(code)))
                self.finishRecording()
            }
        }
    }
    private func finishRecording() {
        guard let folder = recordingFolder, let destination = recordingDestination else { return }
        let source = folder.appendingPathComponent("source.mp4"), fps = recordingFPS
        exporting = true; exportProgress = 0; recordingStatus = L("Exporting %@ FPS…", String(fps))
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try VideoExporter.export(source: source, destination: destination, fps: fps) { value in
                DispatchQueue.main.async { self.exportProgress = value }
            } }
            var recovery: URL?
            if case .failure = result, FileManager.default.fileExists(atPath: source.path) {
                let saved = destination.deletingLastPathComponent().appendingPathComponent("Android-source-\(UUID().uuidString).mp4")
                do { try FileManager.default.moveItem(at: source, to: saved); recovery = saved }
                catch { recovery = source }
            }
            if recovery != source { try? FileManager.default.removeItem(at: folder) }
            DispatchQueue.main.async {
                self.exporting = false; self.recordingFolder = nil; self.recordingDestination = nil
                if CaptureLifecycle.current === self { CaptureLifecycle.current = nil }
                switch result {
                case .success:
                    self.lastSavedURL = destination
                    self.recordingStatus = L("Recording saved at %@ FPS: %@", String(fps), destination.path)
                case .failure(let error):
                    self.lastSavedURL = recovery
                    self.recordingStatus = error.localizedDescription
                    if let recovery { self.recordingStatus += "\n" + L("Original recording kept for recovery: %@", recovery.path) }
                }
                let completion = self.quitCompletion; self.quitCompletion = nil
                if case .success = result { completion?(true) } else { completion?(false) }
            }
        }
    }
    func stop() { if let process, process.isRunning { stopRequested = true; process.terminate() } }
}

final class CaptureLifecycle: NSObject, NSApplicationDelegate {
    static weak var current: ScreenMirrorRunner?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let runner = Self.current, runner.hasPendingRecording else { return .terminateNow }
        runner.quitCompletion = { success in sender.reply(toApplicationShouldTerminate: success) }
        runner.stop()
        return .terminateLater
    }
}

