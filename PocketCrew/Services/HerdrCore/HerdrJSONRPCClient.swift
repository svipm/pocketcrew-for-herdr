import Foundation

protocol HerdrLineTransport: Sendable {
    func send(_ line: Data) async throws
    func incomingLines() async -> AsyncThrowingStream<Data, Error>
    func close() async
}

struct HerdrJSONRPCNotification: Sendable, Equatable {
    let method: String
    let params: HerdrJSONValue?
}

enum HerdrJSONRPCError: Error, LocalizedError, Sendable, Equatable {
    case notStarted
    case disconnected
    case requestTimedOut(method: String)
    case requestCancelled
    case remote(code: Int, message: String, data: HerdrJSONValue?)
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .notStarted: return "Herdr 连接尚未启动。"
        case .disconnected: return "Herdr 连接已断开。"
        case .requestTimedOut(let method): return "Herdr 请求超时（\(method)）。"
        case .requestCancelled: return "Herdr 请求已取消。"
        case .remote(_, let message, _): return message
        case .malformedResponse: return "Herdr 返回了无效的 JSON-RPC 响应。"
        }
    }
}

private struct HerdrJSONRPCRequest: Encodable {
    let jsonrpc = "2.0"
    let id: UInt64
    let method: String
    let params: HerdrJSONValue
}

private struct HerdrJSONRPCFailure: Decodable {
    let code: Int
    let message: String
    let data: HerdrJSONValue?
}

private struct HerdrJSONRPCEnvelope: Decodable {
    let jsonrpc: String
    let id: UInt64?
    let method: String?
    let params: HerdrJSONValue?
    let result: HerdrJSONValue?
    let error: HerdrJSONRPCFailure?
}

actor HerdrJSONRPCClient {
    private struct PendingRequest {
        let continuation: CheckedContinuation<HerdrJSONValue, Error>
        var timeoutTask: Task<Void, Never>?
    }

    private let transport: any HerdrLineTransport
    private var nextID: UInt64 = 1
    private var pending: [UInt64: PendingRequest] = [:]
    private var cancelledBeforeRegister: Set<UInt64> = []
    private var notificationSubscribers: [UUID: AsyncStream<HerdrJSONRPCNotification>.Continuation] = [:]
    private var readerTask: Task<Void, Never>?
    private var didStart = false
    private var isDisconnected = false
    private var didReceiveValidEnvelope = false
    private var ignoredPreambleLines = 0
    private let maximumPreambleLines = 5

    init(transport: any HerdrLineTransport) {
        self.transport = transport
    }

    func start() async {
        guard !didStart else { return }
        didStart = true
        let lines = await transport.incomingLines()
        readerTask = Task { [weak self] in
            do {
                for try await line in lines {
                    try Task.checkCancellation()
                    await self?.receive(line)
                }
                await self?.disconnect()
            } catch is CancellationError {
                await self?.disconnect()
            } catch {
                await self?.disconnect()
            }
        }
    }

    func request(
        method: String,
        params: HerdrJSONValue = .object([:]),
        timeout: Duration = .seconds(20)
    ) async throws -> HerdrJSONValue {
        guard didStart else { throw HerdrJSONRPCError.notStarted }
        guard !isDisconnected else { throw HerdrJSONRPCError.disconnected }
        guard !Task.isCancelled else { throw HerdrJSONRPCError.requestCancelled }
        guard nextID < UInt64.max else { throw HerdrJSONRPCError.malformedResponse }

        let id = nextID
        nextID += 1
        var line = try JSONEncoder().encode(HerdrJSONRPCRequest(id: id, method: method, params: params))
        line.append(0x0A)
        let wireLine = line

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<HerdrJSONValue, Error>) in
                if isDisconnected {
                    continuation.resume(throwing: HerdrJSONRPCError.disconnected)
                    return
                }
                if cancelledBeforeRegister.remove(id) != nil || Task.isCancelled {
                    continuation.resume(throwing: HerdrJSONRPCError.requestCancelled)
                    return
                }

                var request = PendingRequest(continuation: continuation)
                request.timeoutTask = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    await self?.reject(id, error: HerdrJSONRPCError.requestTimedOut(method: method))
                }
                pending[id] = request

                Task { [weak self, transport = self.transport, wireLine] in
                    do {
                        try await transport.send(wireLine)
                    } catch {
                        await self?.reject(id, error: error)
                    }
                }
            }
        } onCancel: {
            Task { [weak self] in await self?.cancelRequest(id) }
        }
    }

    func notifications() -> AsyncStream<HerdrJSONRPCNotification> {
        let (stream, continuation) = AsyncStream.makeStream(of: HerdrJSONRPCNotification.self)
        let subscriberID = UUID()
        notificationSubscribers[subscriberID] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(subscriberID) }
        }
        return stream
    }

    func close() async {
        readerTask?.cancel()
        readerTask = nil
        await transport.close()
        disconnect()
    }

    private func receive(_ line: Data) {
        guard let envelope = try? JSONDecoder().decode(HerdrJSONRPCEnvelope.self, from: line),
              envelope.jsonrpc == "2.0" else {
            // Allow a small number of non-JSON shell banner lines before the first JSON-RPC frame.
            if !didReceiveValidEnvelope, ignoredPreambleLines < maximumPreambleLines {
                ignoredPreambleLines += 1
                return
            }
            disconnect()
            return
        }

        didReceiveValidEnvelope = true

        if let method = envelope.method {
            let notification = HerdrJSONRPCNotification(method: method, params: envelope.params)
            notificationSubscribers.values.forEach { $0.yield(notification) }
            return
        }

        guard let id = envelope.id, let request = pending.removeValue(forKey: id) else { return }
        request.timeoutTask?.cancel()
        if let failure = envelope.error {
            request.continuation.resume(throwing: HerdrJSONRPCError.remote(
                code: failure.code,
                message: failure.message,
                data: failure.data
            ))
        } else if let result = envelope.result {
            request.continuation.resume(returning: result)
        } else {
            request.continuation.resume(throwing: HerdrJSONRPCError.malformedResponse)
        }
    }

    private func cancelRequest(_ id: UInt64) {
        if let request = pending.removeValue(forKey: id) {
            request.timeoutTask?.cancel()
            request.continuation.resume(throwing: HerdrJSONRPCError.requestCancelled)
        } else if !isDisconnected {
            cancelledBeforeRegister.insert(id)
        }
    }

    private func reject(_ id: UInt64, error: Error) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeoutTask?.cancel()
        request.continuation.resume(throwing: error)
    }

    private func disconnect() {
        guard !isDisconnected else { return }
        isDisconnected = true
        for request in pending.values {
            request.timeoutTask?.cancel()
            request.continuation.resume(throwing: HerdrJSONRPCError.disconnected)
        }
        pending.removeAll()
        cancelledBeforeRegister.removeAll()
        notificationSubscribers.values.forEach { $0.finish() }
        notificationSubscribers.removeAll()
    }

    private func removeSubscriber(_ id: UUID) {
        notificationSubscribers.removeValue(forKey: id)
    }
}
