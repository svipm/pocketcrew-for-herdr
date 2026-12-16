import XCTest
@testable import PocketCrew

final class FramedHerdrLineTransportTests: XCTestCase {
    func testTurnsPartialByteStreamReadsIntoJsonLines() async throws {
        let stream = LoopbackByteStream()
        let transport = FramedHerdrLineTransport(byteStream: stream)
        let lines = await transport.incomingLines()
        let reader = Task { () throws -> [Data] in
            var values: [Data] = []
            for try await line in lines { values.append(line) }
            return values
        }

        await stream.emit(Data([65, 66]))
        await stream.emit(Data([67, 10, 68, 10]))
        await stream.finish()

        let framedLines = try await reader.value
        XCTAssertEqual(framedLines, [Data([65, 66, 67]), Data([68])])
    }
}

private actor LoopbackByteStream: HerdrByteStream {
    private let stream: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation

    init() {
        let pair = AsyncThrowingStream<Data, Error>.makeStream()
        stream = pair.stream
        continuation = pair.continuation
    }

    func send(_ bytes: Data) async throws { continuation.yield(bytes) }
    func incomingBytes() async -> AsyncThrowingStream<Data, Error> { stream }
    func emit(_ bytes: Data) { continuation.yield(bytes) }
    func finish() { continuation.finish() }
    func close() async { continuation.finish() }
}
