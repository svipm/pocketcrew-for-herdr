import XCTest
@testable import PocketCrew

final class JSONLineFramerTests: XCTestCase {
    func testFramesAcrossChunksAndStripsCarriageReturn() throws {
        var framer = JSONLineFramer()

        XCTAssertEqual(try framer.append(Data("{\"id\":1".utf8)), [])
        XCTAssertEqual(try framer.append(Data("}\r\n{\"id\":2}\n".utf8)), [
            Data("{\"id\":1}".utf8),
            Data("{\"id\":2}".utf8)
        ])
        XCTAssertEqual(framer.bufferedByteCount, 0)
    }

    func testIgnoresEmptyLinesAndKeepsPartialLine() throws {
        var framer = JSONLineFramer()

        XCTAssertEqual(try framer.append(Data("\npartial".utf8)), [])
        XCTAssertEqual(framer.bufferedByteCount, 7)
        XCTAssertEqual(try framer.append(Data("\n".utf8)), [Data("partial".utf8)])
    }

    func testRejectsOversizedIncompleteLine() {
        var framer = JSONLineFramer(maximumLineLength: 4)

        XCTAssertThrowsError(try framer.append(Data("12345".utf8))) { error in
            XCTAssertEqual(error as? JSONLineFramer.FramingError, .lineTooLong(maximumBytes: 4))
        }
        XCTAssertEqual(framer.bufferedByteCount, 0)
    }

    func testRejectsOversizedCompleteLine() {
        var framer = JSONLineFramer(maximumLineLength: 4)

        XCTAssertThrowsError(try framer.append(Data("12345\n".utf8))) { error in
            XCTAssertEqual(error as? JSONLineFramer.FramingError, .lineTooLong(maximumBytes: 4))
        }
    }
}
