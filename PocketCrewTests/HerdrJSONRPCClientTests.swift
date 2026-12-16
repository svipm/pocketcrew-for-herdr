import XCTest
@testable import PocketCrew

final class HerdrJSONRPCClientTests: XCTestCase {
    func testRequestReceivesCorrelatedResult() async throws {
        let transport = LoopbackTransport()
        let client = HerdrJSONRPCClient(transport: transport)
        await client.start()

        let result = try await client.request(method: "hello")
        XCTAssertEqual(result, .object(["accepted": .bool(true)]))
    }

    func testNotificationsAreDeliveredSeparatelyFromResponses() async throws {
        let transport = LoopbackTransport()
        let client = HerdrJSONRPCClient(transport: transport)
        await client.start()
        let notifications = await client.notifications()

        await transport.emitEvent()
        var iterator = notifications.makeAsyncIterator()
        let event = await iterator.next()

        XCTAssertEqual(event, HerdrJSONRPCNotification(
            method: "event",
            params: .object(["seq": .integer(4)])
        ))
    }

    func testRejectsRequestsBeforeTheReaderStarts() async {
        let client = HerdrJSONRPCClient(transport: LoopbackTransport())

        do {
            _ = try await client.request(method: "hello")
            XCTFail("A request before start should fail.")
        } catch {
            XCTAssertEqual(error as? HerdrJSONRPCError, .notStarted)
        }
    }

    func testIgnoresNonJSONStartupBannerBeforeFirstValidEnvelope() async throws {
        let transport = LoopbackTransport()
        let client = HerdrJSONRPCClient(transport: transport)
        await client.start()

        await transport.emitRawLine(Data("Welcome to PowerShell".utf8))
        let result = try await client.request(method: "hello")
        XCTAssertEqual(result, .object(["accepted": .bool(true)]))
    }

    func testCancelledRequestFailsImmediatelyWithRequestCancelled() async {
        let transport = SilentTransport()
        let client = HerdrJSONRPCClient(transport: transport)
        await client.start()

        let task = Task {
            try await client.request(method: "hello", timeout: .seconds(30))
        }
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Cancelled request should throw.")
        } catch {
            XCTAssertEqual(error as? HerdrJSONRPCError, .requestCancelled)
        }
    }
}

private actor LoopbackTransport: HerdrLineTransport {
    private let stream: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation

    init() {
        let pair = AsyncThrowingStream<Data, Error>.makeStream()
        stream = pair.stream
        continuation = pair.continuation
    }

    func incomingLines() async -> AsyncThrowingStream<Data, Error> { stream }

    func send(_ line: Data) async throws {
        let requestData = Data(line.dropLast())
        let request = try JSONSerialization.jsonObject(with: requestData) as? [String: Any]
        guard let id = request?["id"] as? Int else { throw HerdrJSONRPCError.malformedResponse }
        let response = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": id,
            "result": ["accepted": true]
        ])
        continuation.yield(response)
    }

    func emitEvent() {
        let event = Data(#"{"jsonrpc":"2.0","method":"event","params":{"seq":4}}"#.utf8)
        continuation.yield(event)
    }

    func emitRawLine(_ data: Data) {
        continuation.yield(data)
    }

    func close() async { continuation.finish() }
}

private actor SilentTransport: HerdrLineTransport {
    private let stream: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation

    init() {
        let pair = AsyncThrowingStream<Data, Error>.makeStream()
        stream = pair.stream
        continuation = pair.continuation
    }

    func incomingLines() async -> AsyncThrowingStream<Data, Error> { stream }
    func send(_ line: Data) async throws {}
    func close() async { continuation.finish() }
}
