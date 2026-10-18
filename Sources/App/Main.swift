import AppKit
import SwiftUI
import AVFoundation

typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct AndroidTransferApp: App {
    @NSApplicationDelegateAdaptor(CaptureLifecycle.self) private var lifecycle
    init() {
        if let index = CommandLine.arguments.firstIndex(of: "--video-export-probe"), CommandLine.arguments.count > index + 3 {
            do {
                let source = URL(fileURLWithPath: CommandLine.arguments[index + 1]), destination = URL(fileURLWithPath: CommandLine.arguments[index + 2])
                let fps = Int(CommandLine.arguments[index + 3]) ?? 0
                try VideoExporter.export(source: source, destination: destination, fps: fps)
                let asset = AVURLAsset(url: destination)
                let track = asset.tracks(withMediaType: .video).first!
                print("Video export OK: \(track.naturalSize.width)x\(track.naturalSize.height), \(track.nominalFrameRate) FPS, \(CMTimeGetSeconds(asset.duration)) seconds")
                exit(0)
            } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
        }
        if let index = CommandLine.arguments.firstIndex(of: "--device-control-probe"), CommandLine.arguments.count > index + 1 {
            do {
                let data = try DeviceController.execute(["-s", CommandLine.arguments[index + 1], "exec-out", "screencap", "-p"])
                guard let bitmap = NSBitmapImageRep(data: data) else { throw CoreError.message("Invalid screen image") }
                print("Screen capture OK: \(bitmap.pixelsWide)x\(bitmap.pixelsHigh), \(data.count) PNG bytes; capture not saved")
                exit(0)
            } catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
        }
        if CommandLine.arguments.contains("--localization-probe") {
            let values = ["language": Bundle.main.preferredLocalizations.first ?? "", "fileTransfer": L("File Transfer"), "deviceControl": L("Device Control"), "version": L("%@ Preview · Native Apple Silicon · macOS 13+", AppVersion.display)]
            print(String(data: try! JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), encoding: .utf8)!)
            exit(0)
        }
        if CommandLine.arguments.contains("--mtp-probe") {
            aft_init()
            let count = aft_devices({ _, _, _, _, _, _ in }, nil)
            print("MTP devices: \(count)")
            exit(count < 0 ? 1 : 0)
        }
    }
    var body: some Scene {
        WindowGroup("Android File Transfer ARM") {
            TabView {
                FilesView().tabItem { Label(L("File Transfer"), systemImage: "arrow.left.arrow.right") }
                DeviceControlView().tabItem { Label(L("Device Control"), systemImage: "hand.tap") }
                ToolsView().tabItem { Label("ADB / Fastboot", systemImage: "terminal") }
                VStack(alignment: .leading, spacing: 16) {
                    Text("Android File Transfer for Mac ARM").font(.title.bold())
                    Text(L("%@ Preview · Native Apple Silicon · macOS 13+", AppVersion.display))
                    Text(L("An independent open-source app using libmtp / libusb, bundled with official Android Platform Tools. Not affiliated with Google's original app."))
                    Text(L("USB 3 throughput and integrity were verified on one Xiaomi 15 Ultra. Other devices and macOS 28 remain unverified. Use compatibility mode if needed."))
                    Link(L("Source and User Guide on GitHub"), destination: URL(string: "https://github.com/HachiMiku39/Android-File-Transfer-for-Mac-ARM")!)
                    Spacer()
                }.padding(30).tabItem { Label(L("About"), systemImage: "info.circle") }
            }.frame(minWidth: 980, minHeight: 700)
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
