import Foundation

/// Splits an SSH byte stream into bounded, newline-delimited JSON messages.
struct JSONLineFramer {
    enum FramingError: Error, Equatable {
        case lineTooLong(maximumBytes: Int)
        case invalidOutboundLine
    }

    private(set) var bufferedByteCount = 0
    private var buffer = Data()
    private let maximumLineLength: Int

    init(maximumLineLength: Int = 1_048_576) {
        self.maximumLineLength = maximumLineLength
    }

    mutating func append(_ bytes: Data) throws -> [Data] {
        buffer.append(bytes)
        var lines: [Data] = []

        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if line.last == 0x0D { line.removeLast() }
            guard line.count <= maximumLineLength else {
                buffer.removeAll(keepingCapacity: false)
                bufferedByteCount = 0
                throw FramingError.lineTooLong(maximumBytes: maximumLineLength)
            }
            if !line.isEmpty { lines.append(line) }
        }

        guard buffer.count <= maximumLineLength else {
            buffer.removeAll(keepingCapacity: false)
            bufferedByteCount = 0
            throw FramingError.lineTooLong(maximumBytes: maximumLineLength)
        }
        bufferedByteCount = buffer.count
        return lines
    }
}
