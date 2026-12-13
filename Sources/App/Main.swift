import AppKit
import SwiftUI
import AVFoundation

typealias ViewState<Value> = SwiftUI.State<Value>

private enum AppSection: String, CaseIterable, Identifiable {
    case files
    case control
    case tools
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: return L("File Transfer")
        case .control: return L("Device Control")
        case .tools: return "ADB / Fastboot"
        case .about: return L("About")
        }
    }

    var systemImage: String {
        switch self {
        case .files: return "arrow.left.arrow.right"
        case .control: return "iphone.radiowaves.left.and.right"
        case .tools: return "terminal.fill"
        case .about: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .files: return BrandPalette.emerald
        case .control: return .teal
        case .tools: return BrandPalette.indigo
        case .about: return BrandPalette.slate
        }
    }
}

private struct SidebarItemButton: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: selected
                                    ? [section.tint, section.tint.opacity(0.78)]
                                    : [section.tint.opacity(0.18), section.tint.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 26, height: 26)
                    Image(systemName: section.systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? .white : section.tint)
                }
                Text(section.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        selected
                            ? Color.accentColor.opacity(0.14)
                            : (hovered ? Color(nsColor: .labelColor).opacity(0.05) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.24) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 88, height: 88)
                        .shadow(color: Color.black.opacity(0.18), radius: 12, y: 5)

                    Text("Android File Transfer for Mac ARM")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)

                    StatusPill(
                        text: L("%@ Preview · Native Apple Silicon · macOS 13+", AppVersion.display),
                        color: BrandPalette.emerald,
                        systemImage: "cpu"
                    )
                }
                .padding(.top, 12)

                SurfaceCard(L("Overview"), systemImage: "sparkles", iconColor: BrandPalette.emerald) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("An independent open-source app using libmtp / libusb, bundled with official Android Platform Tools. Not affiliated with Google's original app."))
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)

                        Divider()

                        Text(L("USB 3 throughput and integrity were verified on one Xiaomi 15 Ultra. Other devices and macOS 28 remain unverified. Use compatibility mode if needed."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 620)

                Link(destination: URL(string: "https://github.com/HachiMiku39/Android-File-Transfer-for-Mac-ARM")!) {
                    Label(L("Source and User Guide on GitHub"), systemImage: "arrow.up.right.square")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
            .padding(28)
        }
    }
}

private struct RootView: View {
    @ViewState private var selection: AppSection = .files

    var body: some View {
        HStack(spacing: 0) {
            // Native-feeling macOS Sidebar
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 34, height: 34)
                        .shadow(color: Color.black.opacity(0.15), radius: 4, y: 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Android Transfer")
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                        Text("v\(AppVersion.display) · arm64")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 14)

                VStack(spacing: 4) {
                    ForEach(AppSection.allCases) { section in
                        SidebarItemButton(section: section, selected: selection == section) {
                            selection = section
                        }
                    }
                }
                .padding(.horizontal, 8)

                Spacer()

                Divider()
                    .padding(.horizontal, 10)

                HStack(spacing: 6) {
                    Image(systemName: "cpu")
                        .font(.caption2)
                        .foregroundStyle(BrandPalette.emerald)
                    Text("Apple Silicon")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("macOS 13+")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .frame(width: 214)
            .background(.ultraThinMaterial)

            Divider()

            // Detail Workspace: preserve MTP & Tools state across switches; unmount Control on leave.
            ZStack {
                FilesView()
                    .opacity(selection == .files ? 1 : 0)
                    .allowsHitTesting(selection == .files)
                    .zIndex(selection == .files ? 1 : 0)

                ToolsView(isVisible: selection == .tools)
                    .opacity(selection == .tools ? 1 : 0)
                    .allowsHitTesting(selection == .tools)
                    .zIndex(selection == .tools ? 1 : 0)

                if selection == .control {
                    DeviceControlView()
                        .zIndex(2)
                }

                if selection == .about {
                    AboutView()
                        .zIndex(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 1040, minHeight: 720)
    }
}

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
                guard let track = asset.tracks(withMediaType: .video).first else { throw CoreError.message("Missing exported video track") }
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
            RootView()
        }
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
