import CryptoKit
import Foundation
import NIOSSH

enum OpenSSHPrivateKeyError: Error, LocalizedError, Equatable {
    case invalidPEMFormat
    case encryptedKeyUnsupported
    case multipleKeysUnsupported
    case unsupportedKeyType(String)
    case malformedKeyData

    var errorDescription: String? {
        switch self {
        case .invalidPEMFormat:
            return "私钥格式无效，请提供标准 OpenSSH 私钥（BEGIN OPENSSH PRIVATE KEY）。"
        case .encryptedKeyUnsupported:
            return "暂不支持带密码短语的加密私钥，请使用未加密的 OpenSSH 私钥。"
        case .multipleKeysUnsupported:
            return "私钥文件包含多个密钥，目前仅支持单个密钥文件。"
        case .unsupportedKeyType(let type):
            return "暂不支持密钥类型 \(type)，请使用 Ed25519（ssh-keygen -t ed25519）或 ECDSA 私钥。"
        case .malformedKeyData:
            return "无法解析 OpenSSH 私钥内容，请检查文件是否完整。"
        }
    }
}

/// Parses unencrypted OpenSSH v1 private keys into `NIOSSHPrivateKey`.
enum OpenSSHPrivateKeyParser {
    private static let beginMarker = "-----BEGIN OPENSSH PRIVATE KEY-----"
    private static let endMarker = "-----END OPENSSH PRIVATE KEY-----"
    private static let authMagic = Data("openssh-key-v1\0".utf8)

    static func parse(_ pem: String) throws -> NIOSSHPrivateKey {
        let trimmed = pem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let beginRange = trimmed.range(of: beginMarker),
              let endRange = trimmed.range(of: endMarker, range: beginRange.upperBound..<trimmed.endIndex) else {
            throw OpenSSHPrivateKeyError.invalidPEMFormat
        }

        let base64Body = trimmed[beginRange.upperBound..<endRange.lowerBound]
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
        guard let raw = Data(base64Encoded: base64Body) else {
            throw OpenSSHPrivateKeyError.invalidPEMFormat
        }

        var reader = SSHBinaryReader(data: raw)
        guard try reader.readBytes(authMagic.count) == authMagic else {
            throw OpenSSHPrivateKeyError.malformedKeyData
        }

        let cipherName = try reader.readUTF8String()
        let kdfName = try reader.readUTF8String()
        _ = try reader.readLengthPrefixedData() // kdf options

        guard cipherName == "none", kdfName == "none" else {
            throw OpenSSHPrivateKeyError.encryptedKeyUnsupported
        }

        let keyCount = try reader.readUInt32()
        guard keyCount == 1 else {
            throw OpenSSHPrivateKeyError.multipleKeysUnsupported
        }

        _ = try reader.readLengthPrefixedData() // public key blob
        let privateSection = try reader.readLengthPrefixedData()

        var privReader = SSHBinaryReader(data: privateSection)
        let check1 = try privReader.readUInt32()
        let check2 = try privReader.readUInt32()
        guard check1 == check2 else {
            throw OpenSSHPrivateKeyError.malformedKeyData
        }

        let keyType = try privReader.readUTF8String()
        switch keyType {
        case "ssh-ed25519":
            _ = try privReader.readLengthPrefixedData() // 32-byte public key
            let secretBlob = try privReader.readLengthPrefixedData() // 32-byte seed + 32-byte public key
            guard secretBlob.count >= 32 else {
                throw OpenSSHPrivateKeyError.malformedKeyData
            }
            let seed = secretBlob.prefix(32)
            let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
            return NIOSSHPrivateKey(ed25519Key: key)

        case "ecdsa-sha2-nistp256":
            let curve = try privReader.readUTF8String()
            guard curve == "nistp256" else { throw OpenSSHPrivateKeyError.malformedKeyData }
            _ = try privReader.readLengthPrefixedData() // public point
            let scalar = try fixedWidthScalar(fromMPInt: try privReader.readLengthPrefixedData(), byteCount: 32)
            let key = try P256.Signing.PrivateKey(rawRepresentation: scalar)
            return NIOSSHPrivateKey(p256Key: key)

        case "ecdsa-sha2-nistp384":
            let curve = try privReader.readUTF8String()
            guard curve == "nistp384" else { throw OpenSSHPrivateKeyError.malformedKeyData }
            _ = try privReader.readLengthPrefixedData()
            let scalar = try fixedWidthScalar(fromMPInt: try privReader.readLengthPrefixedData(), byteCount: 48)
            let key = try P384.Signing.PrivateKey(rawRepresentation: scalar)
            return NIOSSHPrivateKey(p384Key: key)

        case "ecdsa-sha2-nistp521":
            let curve = try privReader.readUTF8String()
            guard curve == "nistp521" else { throw OpenSSHPrivateKeyError.malformedKeyData }
            _ = try privReader.readLengthPrefixedData()
            let scalar = try fixedWidthScalar(fromMPInt: try privReader.readLengthPrefixedData(), byteCount: 66)
            let key = try P521.Signing.PrivateKey(rawRepresentation: scalar)
            return NIOSSHPrivateKey(p521Key: key)

        default:
            throw OpenSSHPrivateKeyError.unsupportedKeyType(keyType)
        }
    }

    private static func fixedWidthScalar(fromMPInt mpint: Data, byteCount: Int) throws -> Data {
        var stripped = mpint
        while stripped.first == 0x00, stripped.count > byteCount {
            stripped.removeFirst()
        }
        guard stripped.count <= byteCount else {
            throw OpenSSHPrivateKeyError.malformedKeyData
        }
        if stripped.count == byteCount {
            return stripped
        }
        return Data(repeating: 0x00, count: byteCount - stripped.count) + stripped
    }
}

private struct SSHBinaryReader {
    private let data: Data
    private var offset: Int = 0

    init(data: Data) {
        self.data = data
    }

    mutating func readUInt32() throws -> UInt32 {
        let bytes = try readBytes(4)
        var value: UInt32 = 0
        for byte in bytes {
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else {
            throw OpenSSHPrivateKeyError.malformedKeyData
        }
        let slice = data.subdata(in: offset..<(offset + count))
        offset += count
        return slice
    }

    mutating func readLengthPrefixedData() throws -> Data {
        let length = Int(try readUInt32())
        return try readBytes(length)
    }

    mutating func readUTF8String() throws -> String {
        let bytes = try readLengthPrefixedData()
        guard let string = String(data: bytes, encoding: .utf8) else {
            throw OpenSSHPrivateKeyError.malformedKeyData
        }
        return string
    }
}
