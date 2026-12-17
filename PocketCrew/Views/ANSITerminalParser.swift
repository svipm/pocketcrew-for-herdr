import Foundation
import SwiftUI
import UIKit

enum ANSITerminalParser {
    private struct TextStyle: Equatable {
        var foreground: Color?
        var background: Color?
        var isBold = false
        var isDim = false
        var isItalic = false
        var isUnderline = false
        var isInverse = false
        var isStrikethrough = false

        mutating func reset() {
            foreground = nil
            background = nil
            isBold = false
            isDim = false
            isItalic = false
            isUnderline = false
            isInverse = false
            isStrikethrough = false
        }
    }

    private static let standardColors: [UIColor] = [
        UIColor(red: 0.15, green: 0.18, blue: 0.21, alpha: 1.0), // 30 Black
        UIColor(red: 0.90, green: 0.34, blue: 0.35, alpha: 1.0), // 31 Red
        UIColor(red: 0.26, green: 0.78, blue: 0.54, alpha: 1.0), // 32 Green
        UIColor(red: 0.90, green: 0.72, blue: 0.28, alpha: 1.0), // 33 Yellow
        UIColor(red: 0.33, green: 0.62, blue: 0.96, alpha: 1.0), // 34 Blue
        UIColor(red: 0.76, green: 0.49, blue: 0.92, alpha: 1.0), // 35 Magenta
        UIColor(red: 0.27, green: 0.78, blue: 0.82, alpha: 1.0), // 36 Cyan
        UIColor(red: 0.84, green: 0.88, blue: 0.91, alpha: 1.0)  // 37 White
    ]

    private static let brightColors: [UIColor] = [
        UIColor(red: 0.48, green: 0.55, blue: 0.60, alpha: 1.0), // 90 Bright Black
        UIColor(red: 1.00, green: 0.48, blue: 0.48, alpha: 1.0), // 91 Bright Red
        UIColor(red: 0.42, green: 0.91, blue: 0.68, alpha: 1.0), // 92 Bright Green
        UIColor(red: 0.99, green: 0.84, blue: 0.44, alpha: 1.0), // 93 Bright Yellow
        UIColor(red: 0.49, green: 0.75, blue: 1.00, alpha: 1.0), // 94 Bright Blue
        UIColor(red: 0.86, green: 0.65, blue: 1.00, alpha: 1.0), // 95 Bright Magenta
        UIColor(red: 0.46, green: 0.90, blue: 0.94, alpha: 1.0), // 96 Bright Cyan
        UIColor(red: 0.98, green: 0.99, blue: 1.00, alpha: 1.0)  // 97 Bright White
    ]

    private static let cubeLevels: [Int] = [0, 95, 135, 175, 215, 255]

    static func parse(
        _ input: String,
        defaultForeground: Color = PocketPalette.terminalForeground,
        defaultBackground: Color? = nil,
        fontSize: CGFloat? = nil
    ) -> AttributedString {
        guard !input.isEmpty else { return AttributedString() }

        let bytes = Array(input.utf8)
        let count = bytes.count

        // Fast path when no ESC byte exists.
        if !bytes.contains(0x1B) {
            let container = makeAttributes(
                for: TextStyle(),
                defaultForeground: defaultForeground,
                defaultBackground: defaultBackground,
                fontSize: fontSize
            )
            return AttributedString(input, attributes: container)
        }

        var result = AttributedString()
        var currentStyle = TextStyle()
        var textBuffer = String()
        textBuffer.reserveCapacity(min(count, 4096))

        func flushBuffer() {
            guard !textBuffer.isEmpty else { return }
            let container = makeAttributes(
                for: currentStyle,
                defaultForeground: defaultForeground,
                defaultBackground: defaultBackground,
                fontSize: fontSize
            )
            result.append(AttributedString(textBuffer, attributes: container))
            textBuffer.removeAll(keepingCapacity: true)
        }

        var i = 0
        var literalStart = 0

        while i < count {
            if bytes[i] != 0x1B {
                i += 1
                continue
            }

            if literalStart < i {
                textBuffer.append(String(decoding: bytes[literalStart..<i], as: UTF8.self))
            }

            let consumed = consumeEscapeSequence(in: bytes, from: i) { sgrRange in
                var nextStyle = currentStyle
                applySGR(bytes: bytes, range: sgrRange, to: &nextStyle)
                if nextStyle != currentStyle {
                    flushBuffer()
                    currentStyle = nextStyle
                }
            }
            i = consumed
            literalStart = i
        }

        if literalStart < count {
            textBuffer.append(String(decoding: bytes[literalStart..<count], as: UTF8.self))
        }
        flushBuffer()

        return result
    }

    static func stripANSI(_ input: String) -> String {
        guard !input.isEmpty else { return input }

        let bytes = Array(input.utf8)
        let count = bytes.count
        if !bytes.contains(0x1B) {
            return input
        }

        var outputBytes: [UInt8] = []
        outputBytes.reserveCapacity(count)

        var i = 0
        var literalStart = 0

        while i < count {
            if bytes[i] != 0x1B {
                i += 1
                continue
            }

            if literalStart < i {
                outputBytes.append(contentsOf: bytes[literalStart..<i])
            }

            i = consumeEscapeSequence(in: bytes, from: i, onSGR: nil)
            literalStart = i
        }

        if literalStart < count {
            outputBytes.append(contentsOf: bytes[literalStart..<count])
        }

        return String(decoding: outputBytes, as: UTF8.self)
    }

    // MARK: - Escape Sequence Scanner

    /// Consumes an escape sequence starting at `start` (where `bytes[start] == 0x1B`)
    /// and returns the index immediately after the sequence.
    private static func consumeEscapeSequence(
        in bytes: [UInt8],
        from start: Int,
        onSGR: ((Range<Int>) -> Void)?
    ) -> Int {
        let count = bytes.count
        let nextIndex = start + 1
        guard nextIndex < count else { return count }

        let lead = bytes[nextIndex]

        switch lead {
        case 0x5B: // CSI: ESC [
            var j = nextIndex + 1
            let paramStart = j
            while j < count && (0x30...0x3F).contains(bytes[j]) {
                j += 1
            }
            let paramEnd = j
            let intermediateStart = j
            while j < count && (0x20...0x2F).contains(bytes[j]) {
                j += 1
            }
            let hasIntermediate = j > intermediateStart

            if j < count && (0x40...0x7E).contains(bytes[j]) {
                let finalByte = bytes[j]
                if finalByte == 0x6D, !hasIntermediate, let onSGR { // 'm' (SGR)
                    let hasPrivatePrefix = paramStart < paramEnd && (0x3C...0x3F).contains(bytes[paramStart])
                    if !hasPrivatePrefix {
                        onSGR(paramStart..<paramEnd)
                    }
                }
                return j + 1
            }
            return j

        case 0x5D, // OSC: ESC ]
             0x50, // DCS: ESC P
             0x58, // SOS: ESC X
             0x5E, // PM:  ESC ^
             0x5F: // APC: ESC _
            var j = nextIndex + 1
            while j < count {
                let byte = bytes[j]
                if byte == 0x07 { // BEL
                    return j + 1
                }
                if byte == 0x1B && j + 1 < count && bytes[j + 1] == 0x5C { // ST (ESC \)
                    return j + 2
                }
                j += 1
            }
            return count

        case 0x20...0x2F:
            // nF escape sequences (e.g. charset designation ESC ( B, ESC # 8)
            var j = nextIndex + 1
            while j < count && (0x20...0x2F).contains(bytes[j]) {
                j += 1
            }
            if j < count && (0x30...0x7E).contains(bytes[j]) {
                return j + 1
            }
            return j

        case 0x30...0x7E:
            // Standard 2-byte Fe/Fp/Fs sequence (e.g. ESC 7, ESC 8, ESC M, ESC =, ESC >)
            return nextIndex + 1

        default:
            return nextIndex
        }
    }

    // MARK: - SGR Parsing

    private static func applySGR(bytes: [UInt8], range: Range<Int>, to style: inout TextStyle) {
        if range.isEmpty {
            style.reset()
            return
        }

        // Tokenize by ';' (0x3B) while retaining colon subparameters for extended colors.
        var tokens: [Range<Int>] = []
        tokens.reserveCapacity(8)
        var tokenStart = range.lowerBound
        var idx = range.lowerBound
        while idx < range.upperBound {
            if bytes[idx] == 0x3B {
                tokens.append(tokenStart..<idx)
                tokenStart = idx + 1
            }
            idx += 1
        }
        tokens.append(tokenStart..<range.upperBound)

        var pos = 0
        while pos < tokens.count {
            let tokenRange = tokens[pos]
            if tokenRange.isEmpty {
                style.reset()
                pos += 1
                continue
            }

            if containsColon(bytes: bytes, range: tokenRange) {
                let subparams = parseColonParams(bytes: bytes, range: tokenRange)
                applyColonSGR(subparams, to: &style)
                pos += 1
                continue
            }

            guard let code = parseUnsignedInt(bytes: bytes, range: tokenRange) else {
                pos += 1
                continue
            }

            switch code {
            case 0:
                style.reset()
            case 1:
                style.isBold = true
            case 2:
                style.isDim = true
            case 3:
                style.isItalic = true
            case 4, 21:
                style.isUnderline = true
            case 7:
                style.isInverse = true
            case 9:
                style.isStrikethrough = true
            case 22:
                style.isBold = false
                style.isDim = false
            case 23:
                style.isItalic = false
            case 24:
                style.isUnderline = false
            case 27:
                style.isInverse = false
            case 29:
                style.isStrikethrough = false
            case 30...37:
                style.foreground = Color(uiColor: standardColors[code - 30])
            case 38:
                let consumed = parseExtendedColor(bytes: bytes, tokens: tokens, from: pos + 1) { color in
                    style.foreground = color
                }
                pos += consumed
            case 39:
                style.foreground = nil
            case 40...47:
                style.background = Color(uiColor: standardColors[code - 40])
            case 48:
                let consumed = parseExtendedColor(bytes: bytes, tokens: tokens, from: pos + 1) { color in
                    style.background = color
                }
                pos += consumed
            case 49:
                style.background = nil
            case 90...97:
                style.foreground = Color(uiColor: brightColors[code - 90])
            case 100...107:
                style.background = Color(uiColor: brightColors[code - 100])
            default:
                break
            }

            pos += 1
        }
    }

    /// Parses semicolon-delimited extended color arguments starting after `38` or `48`.
    /// Returns the number of extra tokens consumed.
    private static func parseExtendedColor(
        bytes: [UInt8],
        tokens: [Range<Int>],
        from index: Int,
        assign: (Color) -> Void
    ) -> Int {
        guard index < tokens.count,
              let mode = parseUnsignedInt(bytes: bytes, range: tokens[index]) else {
            return 0
        }

        if mode == 5, index + 1 < tokens.count {
            if let paletteIndex = parseUnsignedInt(bytes: bytes, range: tokens[index + 1]) {
                assign(color256(paletteIndex))
            }
            return 2
        }

        if mode == 2, index + 3 < tokens.count {
            let r = parseUnsignedInt(bytes: bytes, range: tokens[index + 1]) ?? 0
            let g = parseUnsignedInt(bytes: bytes, range: tokens[index + 2]) ?? 0
            let b = parseUnsignedInt(bytes: bytes, range: tokens[index + 3]) ?? 0
            assign(rgbColor(r: r, g: g, b: b))
            return 4
        }

        return 0
    }

    private static func applyColonSGR(_ params: [Int?], to style: inout TextStyle) {
        guard let first = params.first, let code = first else { return }
        guard code == 38 || code == 48 else {
            if code == 4 {
                style.isUnderline = (params.dropFirst().first ?? 1) != 0
            }
            return
        }

        guard params.count >= 2, let mode = params[1] else { return }
        let color: Color?
        if mode == 5, params.count >= 3, let paletteIndex = params[2] {
            color = color256(paletteIndex)
        } else if mode == 2 {
            // Supports both `38:2:r:g:b` and ITU T.416 `38:2:<colorspace>:r:g:b`
            if params.count >= 6 {
                color = rgbColor(r: params[3] ?? 0, g: params[4] ?? 0, b: params[5] ?? 0)
            } else if params.count >= 5 {
                color = rgbColor(r: params[2] ?? 0, g: params[3] ?? 0, b: params[4] ?? 0)
            } else {
                color = nil
            }
        } else {
            color = nil
        }

        guard let resolved = color else { return }
        if code == 38 {
            style.foreground = resolved
        } else {
            style.background = resolved
        }
    }

    private static func containsColon(bytes: [UInt8], range: Range<Int>) -> Bool {
        var i = range.lowerBound
        while i < range.upperBound {
            if bytes[i] == 0x3A { return true }
            i += 1
        }
        return false
    }

    private static func parseColonParams(bytes: [UInt8], range: Range<Int>) -> [Int?] {
        var result: [Int?] = []
        var start = range.lowerBound
        var i = range.lowerBound
        while i < range.upperBound {
            if bytes[i] == 0x3A {
                result.append(start < i ? parseUnsignedInt(bytes: bytes, range: start..<i) : nil)
                start = i + 1
            }
            i += 1
        }
        result.append(start < range.upperBound ? parseUnsignedInt(bytes: bytes, range: start..<range.upperBound) : nil)
        return result
    }

    private static func parseUnsignedInt(bytes: [UInt8], range: Range<Int>) -> Int? {
        guard !range.isEmpty else { return nil }
        var value = 0
        var i = range.lowerBound
        while i < range.upperBound {
            let b = bytes[i]
            guard b >= 0x30 && b <= 0x39 else { return nil }
            let digit = Int(b - 0x30)
            if value > (Int.max - digit) / 10 {
                return nil
            }
            value = value * 10 + digit
            i += 1
        }
        return value
    }

    // MARK: - Color Helpers

    private static func color256(_ index: Int) -> Color {
        let clamped = min(max(index, 0), 255)
        switch clamped {
        case 0...7:
            return Color(uiColor: standardColors[clamped])
        case 8...15:
            return Color(uiColor: brightColors[clamped - 8])
        case 16...231:
            let cube = clamped - 16
            let r = cubeLevels[cube / 36]
            let g = cubeLevels[(cube / 6) % 6]
            let b = cubeLevels[cube % 6]
            return rgbColor(r: r, g: g, b: b)
        default:
            let gray = 8 + (clamped - 232) * 10
            return rgbColor(r: gray, g: gray, b: gray)
        }
    }

    private static func rgbColor(r: Int, g: Int, b: Int) -> Color {
        let red = CGFloat(min(max(r, 0), 255)) / 255.0
        let green = CGFloat(min(max(g, 0), 255)) / 255.0
        let blue = CGFloat(min(max(b, 0), 255)) / 255.0
        return Color(uiColor: UIColor(red: red, green: green, blue: blue, alpha: 1.0))
    }

    // MARK: - Attribute Construction

    private static func makeAttributes(
        for style: TextStyle,
        defaultForeground: Color,
        defaultBackground: Color?,
        fontSize: CGFloat?
    ) -> AttributeContainer {
        var container = AttributeContainer()

        var fg = style.foreground ?? defaultForeground
        var bg = style.background ?? defaultBackground

        if style.isInverse {
            let swappedFg = bg ?? PocketPalette.terminalBackground
            let swappedBg = fg
            fg = swappedFg
            bg = swappedBg
        }

        if style.isDim {
            fg = fg.opacity(0.58)
        }

        container.foregroundColor = fg
        if let bg {
            container.backgroundColor = bg
        }

        if style.isUnderline {
            container.underlineStyle = .single
        }
        if style.isStrikethrough {
            container.strikethroughStyle = .single
        }

        var intent: InlinePresentationIntent = []
        if style.isBold {
            intent.insert(.stronglyEmphasized)
        }
        if style.isItalic {
            intent.insert(.emphasized)
        }
        if !intent.isEmpty {
            container.inlinePresentationIntent = intent
        }

        if let fontSize {
            var font = Font.system(size: fontSize, weight: style.isBold ? .bold : .regular, design: .monospaced)
            if style.isItalic {
                font = font.italic()
            }
            container.font = font
        }

        return container
    }
}
