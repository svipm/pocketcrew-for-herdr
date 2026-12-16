import Foundation

struct HerdrCoreInfo: Decodable, Equatable, Sendable {
    let id: String
    let name: String
}

struct HerdrHelloResult: Decodable, Equatable, Sendable {
    let generation: UInt32
    let version: String
    let core: HerdrCoreInfo
    let framed: Bool
    let methods: [String]
    let features: [String]
}

struct HerdrProgramStatus: Decodable, Equatable, Sendable {
    let state: String
    let title: String?
    let app: String?
    let msg: String?
    let kind: String?
    let progress: UInt8?
}

struct HerdrTerminal: Decodable, Equatable, Sendable, Identifiable {
    let address: String
    let argv: [String]?
    let cwd: String?
    let createdMilliseconds: UInt64?
    let finishedMilliseconds: UInt64?
    let statusMilliseconds: UInt64?
    let foreground: HerdrJSONValue?
    let labels: [String: String]?
    let name: String?
    let reported: Bool?
    let state: String
    let status: HerdrProgramStatus?
    let title: String?
    let turn: UInt64?

    var id: String { address }

    enum CodingKeys: String, CodingKey {
        case address
        case argv
        case cwd
        case createdMilliseconds = "created_ms"
        case finishedMilliseconds = "finished_ms"
        case statusMilliseconds = "status_ms"
        case foreground
        case labels
        case name
        case reported
        case state
        case status
        case title
        case turn
    }
}

struct HerdrTerminalListResult: Decodable, Equatable, Sendable {
    let terminals: [HerdrTerminal]
    let hiddenFinished: Int

    enum CodingKeys: String, CodingKey {
        case terminals
        case hiddenFinished = "hidden_finished"
    }
}

struct HerdrTerminalReadResult: Decodable, Equatable, Sendable {
    let text: String
    let complete: Bool
    let how: String
    let why: String?
}

struct HerdrTerminalSendResult: Decodable, Equatable, Sendable {
    let turn: UInt64
    let status: String?
    let started: Bool?
}

enum HerdrCoreAPIError: Error, LocalizedError, Equatable {
    case methodUnavailable(String)
    case invalidResult(String)

    var errorDescription: String? {
        switch self {
        case .methodUnavailable(let method):
            return "当前电脑上的 Herdr Core 不支持接口 \(method)。"
        case .invalidResult(let method):
            return "Herdr Core 返回了无法解析的 \(method) 响应。"
        }
    }
}

/// Typed wrappers around the line-mode methods used by the mobile inbox.
actor HerdrCoreAPI {
    private let rpc: HerdrJSONRPCClient
    private var helloResult: HerdrHelloResult?

    init(rpc: HerdrJSONRPCClient) {
        self.rpc = rpc
    }

    func start() async throws -> HerdrHelloResult {
        await rpc.start()
        let result = try await rpc.request(method: "hello", params: .object([
            "framed": .bool(false),
            "generation": .null
        ]))
        let hello: HerdrHelloResult = try decode(result, method: "hello")
        helloResult = hello
        return hello
    }

    func listTerminals(includeFinished: Bool = false) async throws -> HerdrTerminalListResult {
        try require("terminal.list")
        let result = try await rpc.request(method: "terminal.list", params: .object([
            "all": .bool(includeFinished)
        ]))
        return try decode(result, method: "terminal.list")
    }

    func readTerminal(_ address: String, historyLines: Int = 200) async throws -> HerdrTerminalReadResult {
        try require("terminal.read")
        let result = try await rpc.request(method: "terminal.read", params: .object([
            "terminal": .string(address),
            "lines": .integer(Int64(max(historyLines, 0)))
        ]))
        return try decode(result, method: "terminal.read")
    }

    func sendMessage(_ text: String, to address: String, force: Bool = false) async throws -> HerdrTerminalSendResult {
        try require("terminal.send")
        let result = try await rpc.request(method: "terminal.send", params: .object([
            "terminal": .string(address),
            "text": .string(text),
            "force": .bool(force),
            "wait": .bool(false)
        ]))
        return try decode(result, method: "terminal.send")
    }

    func interruptTerminal(_ address: String) async throws {
        try require("terminal.interrupt")
        _ = try await rpc.request(method: "terminal.interrupt", params: .object([
            "terminal": .string(address)
        ]))
    }

    func close() async {
        await rpc.close()
        helloResult = nil
    }

    private func require(_ method: String) throws {
        guard let helloResult else { throw HerdrJSONRPCError.notStarted }
        guard helloResult.methods.contains(method) else { throw HerdrCoreAPIError.methodUnavailable(method) }
    }

    private func decode<T: Decodable>(_ value: HerdrJSONValue, method: String) throws -> T {
        do {
            let data = try JSONEncoder().encode(value)
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw HerdrCoreAPIError.invalidResult(method)
        }
    }
}
