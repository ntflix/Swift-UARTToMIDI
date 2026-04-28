import Foundation

public struct MACAddress: Equatable, Hashable, Sendable {
    public let bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)

    public init(
        _ byte0: UInt8, _ byte1: UInt8, _ byte2: UInt8, _ byte3: UInt8, _ byte4: UInt8,
        _ byte5: UInt8
    ) {
        self.bytes = (byte0, byte1, byte2, byte3, byte4, byte5)
    }

    public init(bytes: some Collection<UInt8>) throws {
        let collected = Array(bytes)
        guard collected.count == 6 else {
            throw BridgeError.invalidFrame("MAC addresses must contain exactly 6 bytes")
        }

        self.init(
            collected[0], collected[1], collected[2], collected[3], collected[4], collected[5])
    }

    public var byteArray: [UInt8] {
        [bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5]
    }

    public var description: String {
        byteArray.map { String(format: "%02x", $0) }.joined(separator: ":")
    }

    public static func == (lhs: MACAddress, rhs: MACAddress) -> Bool {
        lhs.byteArray == rhs.byteArray
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(bytes.0)
        hasher.combine(bytes.1)
        hasher.combine(bytes.2)
        hasher.combine(bytes.3)
        hasher.combine(bytes.4)
        hasher.combine(bytes.5)
    }
}

public enum MIDIEventType: UInt8, CaseIterable, Sendable {
    case noteOn = 0x90
    case noteOff = 0x80
    case controlChange = 0xB0
    case programChange = 0xC0
    case pitchBend = 0xE0
    case aftertouch = 0xD0
    case polyAftertouch = 0xA0
    case sysExPassthrough = 0xF0
}

public struct MIDIEventFrame: Equatable, Sendable {
    public let sourceMAC: MACAddress
    public let midiChannel: UInt8
    public let eventType: MIDIEventType
    public let dataA: UInt8
    public let dataB: UInt8
    public let sysexBody: [UInt8]

    public init(
        sourceMAC: MACAddress,
        midiChannel: UInt8,
        eventType: MIDIEventType,
        dataA: UInt8,
        dataB: UInt8,
        sysexBody: some Collection<UInt8> = []
    ) {
        self.sourceMAC = sourceMAC
        self.midiChannel = midiChannel & 0x0F
        self.eventType = eventType
        self.dataA = dataA
        self.dataB = dataB
        self.sysexBody = Array(sysexBody)
    }

    public init(decodedBytes bytes: some Collection<UInt8>) throws {
        let decoded = Array(bytes)
        guard decoded.count >= 10 else {
            throw BridgeError.invalidFrame("COBS payload is too short to contain a MIDIEventFrame")
        }

        let mac = try MACAddress(bytes: decoded[0..<6])
        guard let eventType = MIDIEventType(rawValue: decoded[7]) else {
            throw BridgeError.invalidFrame(
                "Unknown MIDI event type 0x\(String(decoded[7], radix: 16))")
        }

        let channel = decoded[6] & 0x0F
        let dataA = decoded[8]
        let dataB = decoded[9]

        if eventType == .sysExPassthrough {
            guard decoded.count >= 11 else {
                throw BridgeError.invalidFrame("SysEx frames must include a payload length byte")
            }

            let length = Int(decoded[10])
            guard decoded.count == 11 + length else {
                throw BridgeError.invalidFrame(
                    "SysEx payload length does not match the decoded frame size")
            }

            self.init(
                sourceMAC: mac,
                midiChannel: channel,
                eventType: eventType,
                dataA: dataA,
                dataB: dataB,
                sysexBody: decoded[11...]
            )
        } else {
            guard decoded.count == 10 else {
                throw BridgeError.invalidFrame(
                    "Non-SysEx frames must be exactly 10 bytes after COBS decoding")
            }

            self.init(
                sourceMAC: mac,
                midiChannel: channel,
                eventType: eventType,
                dataA: dataA,
                dataB: dataB
            )
        }
    }

    public func rawBytes() -> [UInt8] {
        var bytes = sourceMAC.byteArray
        bytes.append(midiChannel & 0x0F)
        bytes.append(eventType.rawValue)
        bytes.append(dataA)
        bytes.append(dataB)

        if eventType == .sysExPassthrough {
            bytes.append(UInt8(clamping: sysexBody.count))
            bytes.append(contentsOf: sysexBody)
        }

        return bytes
    }

    public func cobsEncodedBytes() -> [UInt8] {
        COBSCoding.encode(rawBytes()) + [0]
    }

    public var sysexMessage: [UInt8] {
        if sysexBody.first == 0xF0, sysexBody.last == 0xF7 {
            return sysexBody
        }

        return [0xF0] + sysexBody + [0xF7]
    }
}

public enum BridgeError: Error, CustomStringConvertible, Sendable {
    case unsupportedPlatform
    case invalidFrame(String)
    case serialOpenFailed(String)
    case serialConfigurationFailed(String)
    case serialReadFailed(String)
    case alsaSequencerFailed(String)
    case midiOutputFailed(String)

    public var description: String {
        switch self {
        case .unsupportedPlatform:
            return "This package is not supported on this platform."
        case .invalidFrame(let message):
            return message
        case .serialOpenFailed(let message):
            return message
        case .serialConfigurationFailed(let message):
            return message
        case .serialReadFailed(let message):
            return message
        case .alsaSequencerFailed(let message):
            return message
        case .midiOutputFailed(let message):
            return message
        }
    }
}
