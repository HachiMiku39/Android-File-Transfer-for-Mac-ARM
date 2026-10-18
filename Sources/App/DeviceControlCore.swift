import Foundation

struct ScreenPoint: Equatable { let x: Int; let y: Int }
enum DeviceInput {
    static func point(x: Double, y: Double, viewWidth: Double, viewHeight: Double, pixelsWide: Int, pixelsHigh: Int) -> ScreenPoint? {
        guard viewWidth > 0, viewHeight > 0, pixelsWide > 0, pixelsHigh > 0,
              x >= 0, y >= 0, x <= viewWidth, y <= viewHeight else { return nil }
        return ScreenPoint(x: min(pixelsWide - 1, Int(x / viewWidth * Double(pixelsWide))),
                           y: min(pixelsHigh - 1, Int(y / viewHeight * Double(pixelsHigh))))
    }
    static func gesture(from: ScreenPoint, to: ScreenPoint, duration: Double, moved: Bool) -> String {
        if !moved && duration < 0.5 { return "input tap \(to.x) \(to.y)" }
        let ms = max(60, min(2000, Int(duration * 1000)))
        return "input swipe \(from.x) \(from.y) \(to.x) \(to.y) \(ms)"
    }
    static func key(_ code: Int) -> String? {
        guard [3, 4, 19, 20, 21, 22, 24, 25, 26, 61, 66, 67, 187, 224].contains(code) else { return nil }
        return "input keyevent \(code)"
    }
    static func text(_ value: String) throws -> String {
        guard !value.isEmpty, value.count <= 512, value.unicodeScalars.allSatisfy({ (32...126).contains($0.value) }), !value.contains("%s") else {
            throw CoreError.message(L("Enter up to 512 ASCII characters. Use the phone keyboard for other languages. The literal sequence %s is unsupported."))
        }
        return "input text " + ArgumentParser.quote(value.replacingOccurrences(of: " ", with: "%s"))
    }
}

enum MirrorConfiguration {
    static func arguments(serial: String, fps: Int) throws -> [String] {
        guard !serial.isEmpty, [30, 60, 120].contains(fps) else { throw CoreError.message(L("Select a device and a supported frame rate.")) }
        return ["--serial", serial, "--max-fps=\(fps)", "--max-size=1920", "--video-codec=h264", "--video-bit-rate=8M", "--no-audio", "--no-clipboard-autosync", "--no-power-on", "--no-terminal-title", "--print-fps"]
    }
}
