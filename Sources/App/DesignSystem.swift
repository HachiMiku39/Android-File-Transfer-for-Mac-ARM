import AppKit
import SwiftUI

enum BrandPalette {
    static let mint = Color(red: 0.16, green: 0.78, blue: 0.56)
    static let emerald = Color(red: 0.10, green: 0.68, blue: 0.45)
    static let indigo = Color(red: 0.35, green: 0.43, blue: 0.94)
    static let amber = Color(red: 0.93, green: 0.58, blue: 0.14)
    static let coral = Color(red: 0.92, green: 0.28, blue: 0.28)
    static let slate = Color(red: 0.46, green: 0.50, blue: 0.57)
    static let terminalHeader = Color(red: 0.13, green: 0.14, blue: 0.17)
    static let terminalBody = Color(red: 0.09, green: 0.10, blue: 0.12)
    static let terminalText = Color(red: 0.87, green: 0.91, blue: 0.96)
    static let stageBackground = Color(red: 0.08, green: 0.09, blue: 0.11)
}

struct SurfaceCard<HeaderTrailing: View, Content: View>: View {
    let title: String?
    let icon: String?
    let iconColor: Color
    let headerTrailing: HeaderTrailing
    let content: Content

    init(
        _ title: String? = nil,
        systemImage: String? = nil,
        iconColor: Color = .accentColor,
        @ViewBuilder trailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.icon = systemImage
        self.iconColor = iconColor
        self.headerTrailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || HeaderTrailing.self != EmptyView.self {
                HStack(spacing: 8) {
                    if let icon {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(iconColor.opacity(0.14))
                                .frame(width: 24, height: 24)
                            Image(systemName: icon)
                                .foregroundStyle(iconColor)
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    if let title {
                        Text(title)
                            .font(.headline)
                    }
                    Spacer(minLength: 8)
                    headerTrailing
                }
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 4, y: 1)
    }
}

extension SurfaceCard where HeaderTrailing == EmptyView {
    init(
        _ title: String? = nil,
        systemImage: String? = nil,
        iconColor: Color = .accentColor,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, systemImage: systemImage, iconColor: iconColor, trailing: { EmptyView() }, content: content)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tint: Color
    let trailing: Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String,
        tint: Color = .accentColor,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tint = tint
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.22), tint.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 38, height: 38)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                    .frame(width: 38, height: 38)
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.bold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color
    var systemImage: String? = nil
    var pulse: Bool = false

    @State private var pulsing = false

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
            } else {
                ZStack {
                    if pulse {
                        Circle()
                            .fill(color.opacity(0.35))
                            .frame(width: 11, height: 11)
                            .scaleEffect(pulsing ? 1.35 : 0.85)
                            .opacity(pulsing ? 0.15 : 0.7)
                            .animation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true), value: pulsing)
                    }
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                }
                .onAppear { if pulse { pulsing = true } }
            }
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(color.opacity(0.28), lineWidth: 0.75)
        )
    }
}

struct DeviceStateBadge: View {
    let state: String

    private var color: Color {
        switch state {
        case "device": return BrandPalette.emerald
        case "unauthorized", "authorizing": return BrandPalette.amber
        case "offline": return BrandPalette.coral
        case "fastboot", "bootloader", "recovery", "sideload": return BrandPalette.indigo
        default: return .secondary
        }
    }

    var body: some View {
        StatusPill(text: state, color: color)
    }
}

struct NoticeBanner: View {
    let text: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        )
    }
}

struct EmptyStateCard: View {
    let systemImage: String
    let title: String
    let subtitle: String
    var tint: Color = .accentColor
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.08))
                    .frame(width: 82, height: 82)
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 60, height: 60)
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

struct FileIconView: View {
    let name: String
    let isFolder: Bool

    var body: some View {
        let spec = iconSpec
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(spec.color.opacity(0.12))
                .frame(width: 22, height: 22)
            Image(systemName: spec.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(spec.color)
        }
    }

    private var iconSpec: (symbol: String, color: Color) {
        if isFolder { return ("folder.fill", .blue) }
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "raw", "dng", "bmp", "svg":
            return ("photo.fill", .pink)
        case "mp4", "mov", "mkv", "avi", "webm", "m4v", "3gp":
            return ("film.fill", .orange)
        case "mp3", "flac", "wav", "aac", "m4a", "ogg", "opus":
            return ("music.note", .purple)
        case "zip", "tar", "gz", "tgz", "7z", "rar", "xz", "bz2":
            return ("doc.zipper", .teal)
        case "apk", "aab", "xapk":
            return ("shippingbox.fill", BrandPalette.emerald)
        case "img", "bin", "iso":
            return ("opticaldisc.fill", BrandPalette.amber)
        case "pdf", "txt", "md", "json", "xml", "log", "csv", "yaml", "yml":
            return ("doc.text.fill", BrandPalette.indigo)
        default:
            return ("doc.fill", .secondary)
        }
    }
}

struct StorageBarView: View {
    let capacity: UInt64
    let free: UInt64

    private var used: UInt64 {
        capacity > free ? capacity - free : 0
    }

    private var ratio: Double {
        guard capacity > 0 else { return 0 }
        return min(max(Double(used) / Double(capacity), 0), 1)
    }

    private var barColor: Color {
        if ratio > 0.9 { return BrandPalette.coral }
        if ratio > 0.75 { return BrandPalette.amber }
        return BrandPalette.emerald
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color(nsColor: .separatorColor).opacity(0.32))
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [barColor.opacity(0.85), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(geo.size.width * ratio, capacity > 0 ? 5 : 0))
                }
            }
            .frame(height: 7)

            HStack(spacing: 6) {
                Text(L("Free: ") + ByteCountFormatter.string(fromByteCount: Int64(clamping: free), countStyle: .file))
                    .fontWeight(.medium)
                if capacity > 0 {
                    Text("/")
                        .foregroundStyle(.tertiary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: capacity), countStyle: .file))
                    Spacer(minLength: 4)
                    Text("\(Int((ratio * 100).rounded()))%")
                        .foregroundStyle(barColor)
                        .fontWeight(.semibold)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}

struct BreadcrumbBar: View {
    let segments: [(UInt32, String)]
    let disabled: Bool
    let onNavigate: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                Button {
                    onNavigate(0)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "internaldrive")
                            .font(.caption)
                        Text("/")
                            .font(.callout.weight(segments.isEmpty ? .semibold : .regular))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(segments.isEmpty ? Color.accentColor.opacity(0.12) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .foregroundStyle(segments.isEmpty ? .primary : .secondary)

                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    let isLast = index == segments.count - 1
                    Button {
                        onNavigate(index + 1)
                    } label: {
                        Text(segment.1)
                            .font(.callout.weight(isLast ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isLast ? Color.accentColor.opacity(0.12) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isLast ? .primary : .secondary)
                }
            }
            .padding(.horizontal, 4)
        }
        .disabled(disabled)
    }
}

struct TerminalOutputBox: View {
    let text: String
    let placeholder: String
    var title: String = L("Console")
    var minHeight: CGFloat = 120
    let onCopy: () -> Void
    let onClear: (() -> Void)?

    @State private var copied = false

    init(
        text: String,
        placeholder: String,
        title: String = L("Console"),
        minHeight: CGFloat = 120,
        onCopy: @escaping () -> Void,
        onClear: (() -> Void)? = nil
    ) {
        self.text = text
        self.placeholder = placeholder
        self.title = title
        self.minHeight = minHeight
        self.onCopy = onCopy
        self.onClear = onClear
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(Color.red.opacity(0.78)).frame(width: 8, height: 8)
                    Circle().fill(Color.yellow.opacity(0.78)).frame(width: 8, height: 8)
                    Circle().fill(Color.green.opacity(0.78)).frame(width: 8, height: 8)
                }
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))
                Spacer()
                if !text.isEmpty {
                    Button {
                        onCopy()
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.semibold))
                            Text(copied ? L("Copied") : L("Copy"))
                                .font(.caption2.weight(.medium))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(copied ? BrandPalette.mint : .white.opacity(0.8))
                    .help(L("Copy"))

                    if let onClear {
                        Button(action: onClear) {
                            HStack(spacing: 4) {
                                Image(systemName: "trash")
                                    .font(.caption2.weight(.semibold))
                                Text(L("Clear"))
                                    .font(.caption2.weight(.medium))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.78))
                        .help(L("Clear"))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(BrandPalette.terminalHeader)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text.isEmpty ? placeholder : text)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(text.isEmpty ? Color.white.opacity(0.45) : BrandPalette.terminalText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                        Color.clear.frame(height: 1).id("terminal-bottom")
                    }
                }
                .onChange(of: text.count) { _ in
                    proxy.scrollTo("terminal-bottom", anchor: .bottom)
                }
            }
            .frame(minHeight: minHeight)
            .background(BrandPalette.terminalBody)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
        )
    }
}
