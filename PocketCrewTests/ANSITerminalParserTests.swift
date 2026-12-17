import SwiftUI
import UIKit
import XCTest
@testable import PocketCrew

final class ANSITerminalParserTests: XCTestCase {
    private func rgbaComponents(of color: Color?) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat)? {
        guard let color else { return nil }
        let uiColor = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return nil
        }
        return (r, g, b, a)
    }

    private func assertColor(
        _ actual: Color?,
        matchesRed expectedR: CGFloat,
        green expectedG: CGFloat,
        blue expectedB: CGFloat,
        alpha expectedA: CGFloat = 1.0,
        accuracy: CGFloat = 0.02,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let rgba = rgbaComponents(of: actual) else {
            XCTFail("Expected resolvable RGB color, got nil", file: file, line: line)
            return
        }
        XCTAssertEqual(rgba.r, expectedR, accuracy: accuracy, "Red mismatch", file: file, line: line)
        XCTAssertEqual(rgba.g, expectedG, accuracy: accuracy, "Green mismatch", file: file, line: line)
        XCTAssertEqual(rgba.b, expectedB, accuracy: accuracy, "Blue mismatch", file: file, line: line)
        XCTAssertEqual(rgba.a, expectedA, accuracy: accuracy, "Alpha mismatch", file: file, line: line)
    }

    func testPlainTextPreservesUTF8AndMultibyteCharacters() {
        let input = "构建完成 ✓ 共耗时 1.2s — PocketCrew"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), input)
        XCTAssertEqual(ANSITerminalParser.stripANSI(input), input)
        XCTAssertEqual(parsed.runs.count, 1)
    }

    func testStandardAndBrightForegroundBackgroundColors() {
        let input = "\u{1B}[31mERR\u{1B}[0m \u{1B}[92;44mOK\u{1B}[0m \u{1B}[103mWARN\u{1B}[m"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), "ERR OK WARN")

        let runs = Array(parsed.runs)
        XCTAssertGreaterThanOrEqual(runs.count, 5)

        // "ERR" -> standard red (31)
        let errRun = runs[0]
        XCTAssertEqual(String(parsed[errRun.range].characters), "ERR")
        assertColor(errRun.foregroundColor, matchesRed: 0.90, green: 0.34, blue: 0.35)
        XCTAssertNil(errRun.backgroundColor)

        // "OK" -> bright green foreground (92) + standard blue background (44)
        let okRun = runs[2]
        XCTAssertEqual(String(parsed[okRun.range].characters), "OK")
        assertColor(okRun.foregroundColor, matchesRed: 0.42, green: 0.91, blue: 0.68)
        assertColor(okRun.backgroundColor, matchesRed: 0.33, green: 0.62, blue: 0.96)

        // "WARN" -> bright yellow background (103)
        let warnRun = runs[4]
        XCTAssertEqual(String(parsed[warnRun.range].characters), "WARN")
        assertColor(warnRun.backgroundColor, matchesRed: 0.99, green: 0.84, blue: 0.44)
    }

    func test256ColorPaletteCubeAndGrayscale() {
        // 196 = cube (5,0,0) -> (255, 0, 0)
        // 244 = grayscale index 12 -> 8 + 12 * 10 = 128 -> (128, 128, 128)
        let input = "\u{1B}[38;5;196mRED\u{1B}[48;5;244mGRAY\u{1B}[0m"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), "REDGRAY")
        let runs = Array(parsed.runs)
        XCTAssertEqual(runs.count, 2)

        assertColor(runs[0].foregroundColor, matchesRed: 1.0, green: 0.0, blue: 0.0)
        XCTAssertNil(runs[0].backgroundColor)

        assertColor(runs[1].foregroundColor, matchesRed: 1.0, green: 0.0, blue: 0.0)
        assertColor(runs[1].backgroundColor, matchesRed: 128.0 / 255.0, green: 128.0 / 255.0, blue: 128.0 / 255.0)
    }

    func testTrueColorRGBForegroundAndBackground() {
        let input = "\u{1B}[38;2;15;107;87;48;2;10;61;52mEMERALD\u{1B}[0m\u{1B}[38:2::255:128:0mORANGE\u{1B}[0m"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), "EMERALDORANGE")
        let runs = Array(parsed.runs)
        XCTAssertEqual(runs.count, 2)

        assertColor(runs[0].foregroundColor, matchesRed: 15.0 / 255.0, green: 107.0 / 255.0, blue: 87.0 / 255.0)
        assertColor(runs[0].backgroundColor, matchesRed: 10.0 / 255.0, green: 61.0 / 255.0, blue: 52.0 / 255.0)

        assertColor(runs[1].foregroundColor, matchesRed: 1.0, green: 128.0 / 255.0, blue: 0.0)
        XCTAssertNil(runs[1].backgroundColor)
    }

    func testBoldDimItalicUnderlineAndReset() {
        let input = "\u{1B}[1;3;4mStyled\u{1B}[22;23;24mPlain\u{1B}[2mDim\u{1B}[0mNormal"
        let baseFG = Color(uiColor: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        let parsed = ANSITerminalParser.parse(input, defaultForeground: baseFG)

        XCTAssertEqual(String(parsed.characters), "StyledPlainDimNormal")
        let runs = Array(parsed.runs)
        XCTAssertEqual(runs.count, 4)

        // Styled: bold + italic + underline
        XCTAssertEqual(runs[0].inlinePresentationIntent, [.stronglyEmphasized, .emphasized])
        XCTAssertEqual(runs[0].underlineStyle, .single)

        // Plain: selective resets 22, 23, 24 cleared bold, italic, underline
        XCTAssertNil(runs[1].inlinePresentationIntent)
        XCTAssertNil(runs[1].underlineStyle)

        // Dim: reduced alpha on foreground
        assertColor(runs[2].foregroundColor, matchesRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.58)

        // Normal: full reset 0 restores full alpha
        assertColor(runs[3].foregroundColor, matchesRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    func testStripsOSCWindowTitlesAndHyperlinks() {
        let input = "\u{1B}]0;PocketCrew — zsh\u{07}Hello \u{1B}]8;;https://example.com\u{1B}\\World\u{1B}]8;;\u{1B}\\\u{1B}]2;Done\u{07}!"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), "Hello World!")
        XCTAssertEqual(ANSITerminalParser.stripANSI(input), "Hello World!")
    }

    func testStripsNonSGRCSICursorAndPrivateModeSequences() {
        let input = "\u{1B}[?25l\u{1B}[2J\u{1B}[1;1H\u{1B}[32mReady\u{1B}[K\u{1B}[0m\u{1B}[?25h"
        let parsed = ANSITerminalParser.parse(input)

        XCTAssertEqual(String(parsed.characters), "Ready")
        XCTAssertEqual(ANSITerminalParser.stripANSI(input), "Ready")

        let runs = Array(parsed.runs)
        XCTAssertEqual(runs.count, 1)
        assertColor(runs[0].foregroundColor, matchesRed: 0.26, green: 0.78, blue: 0.54)
    }

    func testStripANSIRemovesAllEscapeSequencesAndHandlesMalformedTail() {
        let input = "line1\u{1B}[31m red\u{1B}[0m\n\u{1B}(Bline2\u{1B}[99;1"
        XCTAssertEqual(ANSITerminalParser.stripANSI(input), "line1 red\nline2")

        let trailingEsc = "done\u{1B}"
        XCTAssertEqual(ANSITerminalParser.stripANSI(trailingEsc), "done")
        XCTAssertEqual(String(ANSITerminalParser.parse(trailingEsc).characters), "done")
    }

    func testHandlesLargeMultiLineTerminalOutputQuickly() {
        var lines: [String] = []
        lines.reserveCapacity(400)
        for index in 0..<400 {
            lines.append(
                "\u{1B}]0;step-\(index)\u{07}\u{1B}[2m[\(index)]\u{1B}[0m \u{1B}[1;32mPASS\u{1B}[0m \u{1B}[38;5;\(index % 256)m测试任务 #\(index)\u{1B}[0m\u{1B}[K"
            )
        }
        let payload = lines.joined(separator: "\n")

        let parsed = ANSITerminalParser.parse(payload, fontSize: 12.5)
        let stripped = ANSITerminalParser.stripANSI(payload)

        XCTAssertEqual(String(parsed.characters), stripped)
        XCTAssertTrue(stripped.contains("[0] PASS 测试任务 #0"))
        XCTAssertTrue(stripped.contains("[399] PASS 测试任务 #399"))
        XCTAssertFalse(stripped.contains("\u{1B}"))
    }
}
