public enum COBSCoding {
    public static func encode(_ bytes: some Collection<UInt8>) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + (bytes.count / 254) + 1)

        var codeIndex = 0
        output.append(0)
        var code: UInt8 = 1

        for byte in bytes {
            if byte == 0 {
                output[codeIndex] = code
                codeIndex = output.count
                output.append(0)
                code = 1
                continue
            }

            output.append(byte)
            code &+= 1

            if code == 0xFF {
                output[codeIndex] = code
                codeIndex = output.count
                output.append(0)
                code = 1
            }
        }

        output[codeIndex] = code
        return output
    }

    public static func decode(_ bytes: some Collection<UInt8>) throws -> [UInt8] {
        var input = Array(bytes)
        if input.last == 0 {
            input.removeLast()
        }

        var output: [UInt8] = []
        output.reserveCapacity(input.count)

        var index = 0
        while index < input.count {
            let code = Int(input[index])
            guard code > 0 else {
                throw BridgeError.invalidFrame("COBS decode encountered a zero code byte")
            }

            index += 1
            let nextIndex = index + code - 1
            guard nextIndex <= input.count else {
                throw BridgeError.invalidFrame("COBS packet is truncated")
            }

            output.append(contentsOf: input[index..<nextIndex])
            index = nextIndex

            if code < 0xFF, index < input.count {
                output.append(0)
            }
        }

        return output
    }
}

struct COBSFramer {
    private var buffer: [UInt8] = []
    private let maximumFrameSize: Int

    init(maximumFrameSize: Int = 512) {
        self.maximumFrameSize = maximumFrameSize
    }

    mutating func push(byte: UInt8) -> [UInt8]? {
        if byte == 0 {
            defer { buffer.removeAll(keepingCapacity: true) }
            return buffer.isEmpty ? nil : buffer
        }

        if buffer.count >= maximumFrameSize {
            buffer.removeAll(keepingCapacity: true)
            return nil
        }

        buffer.append(byte)
        return nil
    }

    mutating func push(bytes: some Sequence<UInt8>) -> [[UInt8]] {
        var frames: [[UInt8]] = []
        for byte in bytes {
            if let frame = push(byte: byte) {
                frames.append(frame)
            }
        }

        return frames
    }
}
