import Foundation

protocol HerdrByteStream: Sendable {
    func send(_ bytes: Data) async throws
    func incomingBytes() async -> AsyncThrowingStream<Data, Error>
    func close() async
}

/// Adapts an SSH-like ordered byte stream to bounded, newline-delimited JSON.
actor FramedHerdrLineTransport: HerdrLineTransport {
    private let byteStream: any HerdrByteStream
    private let maximumLineLength: Int
    private var framer: JSONLineFramer
    private var lineStream: AsyncThrowingStream<Data, Error>?
    private var lineContinuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var readerTask: Task<Void, Never>?
    private var isClosed = false
    private var hasClosedByteStream = false

    init(byteStream: any HerdrByteStream, maximumLineLength: Int = 1_048_576) {
        self.byteStream = byteStream
        self.maximumLineLength = maximumLineLength
        self.framer = JSONLineFramer(maximumLineLength: maximumLineLength)
    }

    func send(_ line: Data) async throws {
        guard !isClosed else { throw HerdrJSONRPCError.disconnected }
        guard line.last == 0x0A else { throw JSONLineFramer.FramingError.invalidOutboundLine }
        guard line.count <= maximumLineLength + 1 else {
            throw JSONLineFramer.FramingError.lineTooLong(maximumBytes: maximumLineLength)
        }
        try await byteStream.send(line)
    }

    func incomingLines() async -> AsyncThrowingStream<Data, Error> {
        if let lineStream { return lineStream }
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        lineStream = stream
        lineContinuation = continuation
        let incomingBytes = await byteStream.incomingBytes()
        readerTask = Task { [weak self] in
            do {
                for try await bytes in incomingBytes {
                    try Task.checkCancellation()
                    try await self?.receive(bytes)
                }
                await self?.finishLines()
            } catch is CancellationError {
                await self?.finishLines()
            } catch {
                await self?.finishLines(throwing: error)
            }
        }
        return stream
    }

    func close() async {
        guard !hasClosedByteStream else { return }
        isClosed = true
        hasClosedByteStream = true
        readerTask?.cancel()
        readerTask = nil
        lineContinuation?.finish()
        lineContinuation = nil
        await byteStream.close()
    }

    private func receive(_ bytes: Data) throws {
        for line in try framer.append(bytes) {
            lineContinuation?.yield(line)
        }
    }

    private func finishLines(throwing error: Error? = nil) {
        guard let lineContinuation else { return }
        if let error {
            lineContinuation.finish(throwing: error)
        } else {
            lineContinuation.finish()
        }
        self.lineContinuation = nil
        isClosed = true
    }
}
