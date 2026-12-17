import Foundation
import NIOCore
import NIOPosix
import NIOSSH

enum SSHSessionError: Error, LocalizedError, Equatable {
    case hostKeyApprovalRequired(profileID: UUID, fingerprint: String)
    case authenticationFailed
    case authenticationMethodUnsupported(String)
    case connectionTimedOut
    case channelCreationFailed
    case execRequestRejected(command: String)
    case remoteCommandExited(code: Int, stderr: String)
    case disconnected

    var errorDescription: String? {
        switch self {
        case .hostKeyApprovalRequired(_, let fingerprint):
            return "首次连接此电脑，需要确认 SSH 主机指纹：\(fingerprint)"
        case .authenticationFailed:
            return "SSH 身份验证失败，请检查用户名、密码或私钥。"
        case .authenticationMethodUnsupported(let method):
            return "电脑的 SSH 服务未启用 \(method) 验证方式。"
        case .connectionTimedOut:
            return "连接超时，请确认电脑在线，并检查局域网或 Tailscale 上的 SSH 地址与端口。"
        case .channelCreationFailed:
            return "无法在 SSH 连接上打开通道。"
        case .execRequestRejected(let command):
            return "远程电脑拒绝执行命令：\(command)。"
        case .remoteCommandExited(let code, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "远程命令异常退出（退出码 \(code)）。请检查电脑上的 Herdr 命令路径和服务状态。"
            }
            return "远程命令异常退出（退出码 \(code)）：\(detail)"
        case .disconnected:
            return "SSH 连接已断开。"
        }
    }
}

private enum PreparedSSHCredential: Sendable {
    case password(String)
    case privateKey(NIOSSHPrivateKey)

    init(credential: SSHCredential) throws {
        switch credential {
        case .password(let password):
            self = .password(password)
        case .privateKey(let pem):
            self = .privateKey(try OpenSSHPrivateKeyParser.parse(pem))
        }
    }
}

/// Manages a single multiplexed NIOSSH client connection, supporting both
/// `exec` byte streams (for `hc connect`) and local TCP port forwarding (`direct-tcpip`) for noVNC.
actor SSHClientSessionManager {
    private let eventLoop: EventLoop
    private let channel: Channel
    private let sshHandler: NIOLoopBound<NIOSSHHandler>
    private var isClosed = false

    private init(eventLoop: EventLoop, channel: Channel, sshHandler: NIOLoopBound<NIOSSHHandler>) {
        self.eventLoop = eventLoop
        self.channel = channel
        self.sshHandler = sshHandler
    }

    static func connect(
        profile: HostProfile,
        credential: SSHCredential,
        hostKeyValidator: @escaping @Sendable (String) async throws -> Void,
        connectTimeoutSeconds: Int64 = 15
    ) async throws -> SSHClientSessionManager {
        let preparedCredential = try PreparedSSHCredential(credential: credential)
        let username = profile.username

        let eventLoop = MultiThreadedEventLoopGroup.singleton.next()
        let authPromise = eventLoop.makePromise(of: Void.self)

        let timeoutTask = eventLoop.scheduleTask(in: .seconds(connectTimeoutSeconds)) {
            authPromise.fail(SSHSessionError.connectionTimedOut)
        }

        let bootstrap = ClientBootstrap(group: eventLoop)
            .connectTimeout(.seconds(connectTimeoutSeconds))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_REUSEADDR), value: 1)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_KEEPALIVE), value: 1)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let authDelegate = SSHCredentialAuthDelegate(username: username, credential: preparedCredential)
                    let serverAuthDelegate = SSHHostKeyValidationDelegate(validator: hostKeyValidator)
                    let sshHandler = NIOSSHHandler(
                        role: .client(
                            SSHClientConfiguration(
                                userAuthDelegate: authDelegate,
                                serverAuthDelegate: serverAuthDelegate
                            )
                        ),
                        allocator: channel.allocator,
                        inboundChildChannelInitializer: nil
                    )
                    let handshakeHandler = SSHHandshakeCompletionHandler(promise: authPromise)
                    try channel.pipeline.syncOperations.addHandler(sshHandler)
                    try channel.pipeline.syncOperations.addHandler(handshakeHandler)
                }
            }

        let channel: Channel
        do {
            channel = try await bootstrap.connect(host: profile.hostname, port: Int(profile.port)).get()
        } catch {
            timeoutTask.cancel()
            authPromise.fail(error)
            throw error
        }

        do {
            try await authPromise.futureResult.get()
            timeoutTask.cancel()
            let boundSSHHandler: NIOLoopBound<NIOSSHHandler> = try await eventLoop.submit {
                let handler = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                return NIOLoopBound(handler, eventLoop: eventLoop)
            }.get()
            return SSHClientSessionManager(eventLoop: eventLoop, channel: channel, sshHandler: boundSSHHandler)
        } catch {
            timeoutTask.cancel()
            try? await channel.close().get()
            throw error
        }
    }

    var isActive: Bool {
        !isClosed && channel.isActive
    }

    func openExecByteStream(command: String) async throws -> SSHExecByteStream {
        guard !isClosed, channel.isActive else { throw SSHSessionError.disconnected }

        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let execStartedPromise = eventLoop.makePromise(of: Void.self)
        let boundSSH = sshHandler
        let parentLoop = eventLoop

        let childChannel: Channel = try await parentLoop.flatSubmit {
            let channelPromise = parentLoop.makePromise(of: Channel.self)
            boundSSH.value.createChannel(channelPromise, channelType: .session) { childChannel, channelType in
                guard channelType == .session else {
                    return childChannel.eventLoop.makeFailedFuture(SSHSessionError.channelCreationFailed)
                }
                return childChannel.eventLoop.makeCompletedFuture {
                    let execHandler = SSHExecStreamHandler(
                        command: command,
                        continuation: continuation,
                        execStartedPromise: execStartedPromise
                    )
                    try childChannel.pipeline.syncOperations.addHandler(execHandler)
                }
            }
            return channelPromise.futureResult
        }.get()

        do {
            try await execStartedPromise.futureResult.get()
        } catch {
            try? await childChannel.close().get()
            throw error
        }

        return SSHExecByteStream(channel: childChannel, stream: stream, continuation: continuation)
    }

    func startLocalPortForward(remoteHost: String, remotePort: Int) async throws -> SSHLocalPortForward {
        guard !isClosed, channel.isActive else { throw SSHSessionError.disconnected }

        let boundSSH = sshHandler
        let parentLoop = eventLoop

        let serverChannel: Channel = try await ServerBootstrap(group: parentLoop, childGroup: parentLoop)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .childChannelInitializer { inboundChannel in
                let originatorAddress = inboundChannel.remoteAddress
                    ?? (try! SocketAddress(ipAddress: "127.0.0.1", port: 0))
                let directTCPIP = SSHChannelType.DirectTCPIP(
                    targetHost: remoteHost,
                    targetPort: remotePort,
                    originatorAddress: originatorAddress
                )

                let promise = inboundChannel.eventLoop.makePromise(of: Channel.self)
                boundSSH.value.createChannel(promise, channelType: .directTCPIP(directTCPIP)) { childChannel, channelType in
                    guard case .directTCPIP = channelType else {
                        return childChannel.eventLoop.makeFailedFuture(SSHSessionError.channelCreationFailed)
                    }
                    return childChannel.eventLoop.makeCompletedFuture {
                        let (ours, theirs) = SSHGlueHandler.matchedPair()
                        try childChannel.pipeline.syncOperations.addHandler(SSHDirectTCPWrapperHandler())
                        try childChannel.pipeline.syncOperations.addHandler(ours)
                        try inboundChannel.pipeline.syncOperations.addHandler(theirs)
                    }
                }
                return promise.futureResult.map { _ in () }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()

        guard let port = serverChannel.localAddress?.port, port > 0, port <= Int(UInt16.max) else {
            try? await serverChannel.close().get()
            throw SSHSessionError.channelCreationFailed
        }

        return SSHLocalPortForward(localPort: UInt16(port), serverChannel: serverChannel)
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        try? await channel.close().get()
    }
}

/// Adapts a bidirectional NIOSSH `exec` child channel to `HerdrByteStream`.
actor SSHExecByteStream: HerdrByteStream {
    private let channel: Channel
    private let stream: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private var isClosed = false

    init(
        channel: Channel,
        stream: AsyncThrowingStream<Data, Error>,
        continuation: AsyncThrowingStream<Data, Error>.Continuation
    ) {
        self.channel = channel
        self.stream = stream
        self.continuation = continuation
    }

    func send(_ bytes: Data) async throws {
        guard !isClosed, channel.isActive else { throw SSHSessionError.disconnected }
        var buffer = channel.allocator.buffer(capacity: bytes.count)
        buffer.writeBytes(bytes)
        let payload = SSHChannelData(type: .channel, data: .byteBuffer(buffer))
        try await channel.writeAndFlush(payload).get()
    }

    func incomingBytes() async -> AsyncThrowingStream<Data, Error> {
        stream
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        continuation.finish()
        try? await channel.close().get()
    }
}

/// Owns a local loopback TCP listener that tunnels traffic to a remote host/port over SSH.
actor SSHLocalPortForward {
    nonisolated let localPort: UInt16
    private let serverChannel: Channel
    private var isClosed = false

    init(localPort: UInt16, serverChannel: Channel) {
        self.localPort = localPort
        self.serverChannel = serverChannel
    }

    func close() async {
        guard !isClosed else { return }
        isClosed = true
        try? await serverChannel.close().get()
    }
}

// MARK: - Private NIOSSH Delegates & Handlers

private final class SSHHostKeyValidationDelegate: NIOSSHClientServerAuthenticationDelegate {
    private let validator: @Sendable (String) async throws -> Void

    init(validator: @escaping @Sendable (String) async throws -> Void) {
        self.validator = validator
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fingerprint = SSHHostKeyFingerprint.fingerprint(for: hostKey)
        let validator = self.validator
        Task {
            do {
                try await validator(fingerprint)
                validationCompletePromise.succeed(())
            } catch {
                validationCompletePromise.fail(error)
            }
        }
    }
}

private final class SSHCredentialAuthDelegate: NIOSSHClientUserAuthenticationDelegate {
    private let username: String
    private var offer: NIOSSHUserAuthenticationOffer.Offer?
    private let requiresPassword: Bool

    init(username: String, credential: PreparedSSHCredential) {
        self.username = username
        switch credential {
        case .password(let password):
            self.offer = .password(.init(password: password))
            self.requiresPassword = true
        case .privateKey(let privateKey):
            self.offer = .privateKey(.init(privateKey: privateKey))
            self.requiresPassword = false
        }
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        guard let offer = self.offer else {
            nextChallengePromise.fail(SSHSessionError.authenticationFailed)
            return
        }

        if requiresPassword {
            guard availableMethods.contains(.password) else {
                nextChallengePromise.fail(SSHSessionError.authenticationMethodUnsupported("密码"))
                return
            }
        } else {
            guard availableMethods.contains(.publicKey) else {
                nextChallengePromise.fail(SSHSessionError.authenticationMethodUnsupported("公钥"))
                return
            }
        }

        self.offer = nil
        nextChallengePromise.succeed(
            NIOSSHUserAuthenticationOffer(username: username, serviceName: "", offer: offer)
        )
    }
}

private final class SSHHandshakeCompletionHandler: ChannelInboundHandler {
    typealias InboundIn = Any

    private let promise: EventLoopPromise<Void>
    private var completed = false

    init(promise: EventLoopPromise<Void>) {
        self.promise = promise
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent {
            succeed()
        }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        fail(error)
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        fail(SSHSessionError.disconnected)
        context.fireChannelInactive()
    }

    private func succeed() {
        guard !completed else { return }
        completed = true
        promise.succeed(())
    }

    private func fail(_ error: Error) {
        guard !completed else { return }
        completed = true
        promise.fail(error)
    }
}

private final class SSHExecStreamHandler: ChannelInboundHandler {
    typealias InboundIn = SSHChannelData

    private let command: String
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private var execStartedPromise: EventLoopPromise<Void>?
    private var stderrBytes = Data()
    private let maxStderrBytes = 4096
    private var exitStatusCode: Int?
    private var finished = false

    init(
        command: String,
        continuation: AsyncThrowingStream<Data, Error>.Continuation,
        execStartedPromise: EventLoopPromise<Void>
    ) {
        self.command = command
        self.continuation = continuation
        self.execStartedPromise = execStartedPromise
    }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { error in
            context.fireErrorCaught(error)
        }
    }

    func channelActive(context: ChannelHandlerContext) {
        let execRequest = SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)
        context.triggerUserOutboundEvent(execRequest, promise: nil)
        context.fireChannelActive()
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case is ChannelSuccessEvent:
            if let promise = execStartedPromise {
                execStartedPromise = nil
                promise.succeed(())
            }
        case is ChannelFailureEvent:
            let error = SSHSessionError.execRequestRejected(command: command)
            failStartupIfNeeded(error)
            finishStream(throwing: error)
            context.close(promise: nil)
        case let status as SSHChannelRequestEvent.ExitStatus:
            // Record the exit status but wait for remote EOF / channelInactive so
            // trailing stdout/stderr packets are not truncated before finishing.
            exitStatusCode = status.exitStatus
        case let channelEvent as ChannelEvent:
            if case .inputClosed = channelEvent {
                completeFromExitStatus()
            }
            context.fireUserInboundEventTriggered(event)
        default:
            context.fireUserInboundEventTriggered(event)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let channelData = unwrapInboundIn(data)
        guard case .byteBuffer(var buffer) = channelData.data,
              let bytes = buffer.readBytes(length: buffer.readableBytes),
              !bytes.isEmpty else {
            return
        }

        switch channelData.type {
        case .channel:
            continuation.yield(Data(bytes))
        case .stdErr:
            if stderrBytes.count < maxStderrBytes {
                let remaining = maxStderrBytes - stderrBytes.count
                stderrBytes.append(contentsOf: bytes.prefix(remaining))
            }
        default:
            break
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        failStartupIfNeeded(error)
        finishStream(throwing: error)
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        completeFromExitStatus()
        context.fireChannelInactive()
    }

    private func completeFromExitStatus() {
        if let code = exitStatusCode {
            if code != 0 {
                let stderr = String(data: stderrBytes, encoding: .utf8) ?? ""
                let error = SSHSessionError.remoteCommandExited(code: code, stderr: stderr)
                failStartupIfNeeded(error)
                finishStream(throwing: error)
            } else {
                finishStream(throwing: nil)
            }
            return
        }

        let stderr = String(data: stderrBytes, encoding: .utf8) ?? ""
        if !stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let error = SSHSessionError.remoteCommandExited(code: -1, stderr: stderr)
            failStartupIfNeeded(error)
            finishStream(throwing: error)
        } else {
            failStartupIfNeeded(SSHSessionError.disconnected)
            finishStream(throwing: nil)
        }
    }

    private func failStartupIfNeeded(_ error: Error) {
        if let promise = execStartedPromise {
            execStartedPromise = nil
            promise.fail(error)
        }
    }

    private func finishStream(throwing error: Error?) {
        guard !finished else { return }
        finished = true
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }
}

/// Unwraps `SSHChannelData` <-> `ByteBuffer` on a `direct-tcpip` child channel.
private final class SSHDirectTCPWrapperHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { error in
            context.fireErrorCaught(error)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let payload = unwrapInboundIn(data)
        guard case .channel = payload.type, case .byteBuffer(let buffer) = payload.data else {
            return
        }
        context.fireChannelRead(wrapInboundOut(buffer))
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let buffer = unwrapOutboundIn(data)
        let wrapped = SSHChannelData(type: .channel, data: .byteBuffer(buffer))
        context.write(wrapOutboundOut(wrapped), promise: promise)
    }
}

/// Bidirectional backpressure-aware glue handler linking a local TCP socket and an SSH direct-tcpip channel.
private final class SSHGlueHandler {
    private var partner: SSHGlueHandler?
    private var context: ChannelHandlerContext?
    private var pendingRead = false

    private init() {}

    static func matchedPair() -> (SSHGlueHandler, SSHGlueHandler) {
        let first = SSHGlueHandler()
        let second = SSHGlueHandler()
        first.partner = second
        second.partner = first
        return (first, second)
    }

    private func partnerWrite(_ data: NIOAny) {
        context?.write(data, promise: nil)
    }

    private func partnerFlush() {
        context?.flush()
    }

    private func partnerWriteEOF() {
        context?.close(mode: .output, promise: nil)
    }

    private func partnerCloseFull() {
        context?.close(promise: nil)
    }

    private func partnerBecameWritable() {
        if pendingRead {
            pendingRead = false
            context?.read()
        }
    }

    private var partnerWritable: Bool {
        context?.channel.isWritable ?? false
    }
}

extension SSHGlueHandler: ChannelDuplexHandler {
    typealias InboundIn = NIOAny
    typealias OutboundIn = NIOAny
    typealias OutboundOut = NIOAny

    func handlerAdded(context: ChannelHandlerContext) {
        self.context = context
        if context.channel.isWritable {
            partner?.partnerBecameWritable()
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        self.context = nil
        self.partner = nil
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        partner?.partnerWrite(data)
    }

    func channelReadComplete(context: ChannelHandlerContext) {
        partner?.partnerFlush()
    }

    func channelInactive(context: ChannelHandlerContext) {
        partner?.partnerCloseFull()
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let event = event as? ChannelEvent, case .inputClosed = event {
            partner?.partnerWriteEOF()
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        partner?.partnerCloseFull()
    }

    func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable {
            partner?.partnerBecameWritable()
        }
    }

    func read(context: ChannelHandlerContext) {
        if let partner, partner.partnerWritable {
            context.read()
        } else {
            pendingRead = true
        }
    }
}
