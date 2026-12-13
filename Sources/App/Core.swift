import Foundation

struct ToolDevice: Identifiable, Equatable {
    let serial: String
    let state: String
    let detail: String
    var id: String { serial }
    var label: String {
        detail.isEmpty ? "\(serial) · \(state)" : "\(serial) · \(state) · \(detail)"
    }
}

enum CoreError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

enum ArgumentParser {
    // Only tokenizes arguments. Never evaluates a host shell, substitutions or pipes.
    static func parse(_ text: String) throws -> [String] {
        var args: [String] = [], current = "", quote: Character?, escaped = false, active = false
        for c in text {
            if escaped { current.append(c); escaped = false; active = true; continue }
            if c == "\\" && quote != "'" { escaped = true; active = true; continue }
            if let q = quote {
                if c == q { quote = nil } else { current.append(c) }
                continue
            }
            if c == "\"" || c == "'" { quote = c; active = true }
            else if c.isWhitespace {
                if active { args.append(current); current = ""; active = false }
            } else { current.append(c); active = true }
        }
        guard quote == nil && !escaped else { throw CoreError.message(L("Unclosed quote or escape sequence.")) }
        if active { args.append(current) }
        return args
    }
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func devices(_ output: String, fastboot: Bool) -> [ToolDevice] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count >= 2, !line.hasPrefix("List of devices"), !line.hasPrefix("*"),
                  ["device", "unauthorized", "authorizing", "offline", "recovery", "sideload", "bootloader", "fastboot"].contains(parts[1]) else { return nil }
            return ToolDevice(serial: parts[0], state: parts[1], detail: parts.dropFirst(2).joined(separator: " "))
        }
    }
    static func targeted(serial: String, arguments: [String]) throws -> [String] {
        guard !serial.isEmpty, !arguments.isEmpty else { throw CoreError.message(L("Select a target device and enter a command first.")) }
        // Keep advanced commands scoped to the selected device, including option=value forms.
        guard !arguments.contains(where: { $0.hasPrefix("-s") || $0.hasPrefix("--serial") || $0 == "-d" || $0 == "-e" || $0.hasPrefix("-t") || $0.hasPrefix("-H") || $0.hasPrefix("-P") || $0.hasPrefix("-L") || $0.hasPrefix("--transport-id") || $0 == "-a" }) else {
            throw CoreError.message(L("Device and server options are managed by the app. Enter only the subcommand."))
        }
        return ["-s", serial] + arguments
    }
    static func safeName(_ s: String) throws -> String {
        guard !s.isEmpty, s != ".", s != "..", !s.contains("/"), !s.contains("\0") else { throw CoreError.message(L("Invalid file name.")) }
        return s
    }
    static func usbLabel(_ speed: Int32) -> String {
        switch speed {
        case 4: return "USB 3 · SuperSpeed 5 Gbps"
        case 5, 6: return "USB 3 · SuperSpeed Plus ≥10 Gbps"
        case 3: return "USB 2 · High Speed 480 Mbps"
        case 2: return "USB · Full Speed 12 Mbps"
        case 1: return "USB · Low Speed 1.5 Mbps"
        default: return L("USB speed unknown")
        }
    }
}

/// Decodes arbitrary byte chunks as UTF-8 without corrupting multi-byte characters split across reads.
struct UTF8StreamDecoder {
    private var pending = Data()

    mutating func decode(_ chunk: Data) -> String {
        guard !chunk.isEmpty else { return "" }
        pending.append(chunk)
        let validCount = completePrefixLength(in: pending)
        guard validCount > 0 else { return "" }
        let ready = pending.prefix(validCount)
        pending.removeFirst(validCount)
        return String(decoding: ready, as: UTF8.self)
    }

    mutating func flush() -> String {
        guard !pending.isEmpty else { return "" }
        defer { pending.removeAll(keepingCapacity: false) }
        return String(decoding: pending, as: UTF8.self)
    }

    private func completePrefixLength(in data: Data) -> Int {
        let count = data.count
        guard count > 0 else { return 0 }
        // Inspect up to the last 3 bytes for an incomplete leading UTF-8 sequence.
        let maxLookback = min(3, count)
        for back in 1...maxLookback {
            let idx = data.index(data.endIndex, offsetBy: -back)
            let byte = data[idx]
            if (byte & 0b1000_0000) == 0 {
                // Pure ASCII byte ends cleanly.
                return count
            } else if (byte & 0b1100_0000) != 0b1000_0000 {
                // Found a leading byte at offset `back` from end.
                let expectedLength: Int
                if (byte & 0b1110_0000) == 0b1100_0000 { expectedLength = 2 }
                else if (byte & 0b1111_0000) == 0b1110_0000 { expectedLength = 3 }
                else if (byte & 0b1111_1000) == 0b1111_0000 { expectedLength = 4 }
                else { return count } // Invalid lead byte; decode immediately.
                return back < expectedLength ? count - back : count
            }
        }
        return count
    }
}
