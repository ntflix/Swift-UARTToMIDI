import Foundation
import SwiftMIDI

#if os(Linux)
    import Glibc
#elseif os(macOS)
    import Darwin
#endif

private func lastErrorString() -> String {
    #if os(Linux)
        String(cString: Glibc.strerror(Glibc.errno))
    #elseif os(macOS)
        String(cString: Darwin.strerror(Darwin.errno))
    #else
        "Unknown error"
    #endif
}

final class BridgeRunner: @unchecked Sendable {
    private let devicePaths: [String]
    private let midiManager: MIDIManager
    private let midiOutput: MIDIOutput

    init(devicePaths: [String], clientName: String) throws {
        self.devicePaths = devicePaths
        self.midiManager = MIDIManager(
            clientName: clientName,
            model: clientName,
            manufacturer: clientName
        )

        try midiManager.start()

        let outputTag = "ESP_NOW_Bridge_Output"
        try midiManager.addOutput(
            name: clientName,
            tag: outputTag,
            uniqueID: .adHoc
        )

        guard let output = midiManager.managedOutputs[outputTag] else {
            throw BridgeError.midiOutputFailed("SwiftMIDI did not create the virtual output port")
        }

        self.midiOutput = output
    }

    func run() throws {
        let devicePaths = devicePaths.isEmpty ? [ALSAMIDISource.defaultDevicePath] : devicePaths

        let group = DispatchGroup()
        let queue = DispatchQueue(
            label: "com.espnowmidi.bridge-reader", qos: .userInitiated, attributes: .concurrent)
        let errorStore = ErrorStore()

        for devicePath in devicePaths {
            group.enter()
            queue.async {
                defer { group.leave() }

                do {
                    try self.runLoop(for: devicePath)
                } catch {
                    errorStore.record(error)
                }
            }
        }

        group.wait()

        if let firstError = errorStore.error {
            throw firstError
        }
    }

    private func runLoop(for devicePath: String) throws {
        let serialReader = SerialReader()
        var backoffMilliseconds = 200
        var framer = COBSFramer()

        while true {
            do {
                try serialReader.runLoop(devicePath: devicePath, framer: &framer) {
                    [midiOutput] frame in
                    let event = try Self.midiEvent(for: frame)
                    print("Sending MIDI event: \(event)")
                    try midiOutput.send(event: event)
                }
                backoffMilliseconds = 200
            } catch SerialReaderError.deviceDisconnected {
                serialReader.close()
                Thread.sleep(forTimeInterval: Double(backoffMilliseconds) / 1000.0)
                backoffMilliseconds = min(backoffMilliseconds * 2, 4_000)
            } catch BridgeError.serialOpenFailed {
                serialReader.close()
                Thread.sleep(forTimeInterval: Double(backoffMilliseconds) / 1000.0)
                backoffMilliseconds = min(backoffMilliseconds * 2, 4_000)
            }
        }
    }

    private static func midiEvent(for frame: MIDIEventFrame) throws -> MIDIEvent {
        guard let channel = UInt4(exactly: frame.midiChannel) else {
            throw BridgeError.invalidFrame("MIDI channel must fit in 4 bits")
        }

        switch frame.eventType {
        case .noteOn:
            guard let note = UInt7(exactly: frame.dataA), let velocity = UInt7(exactly: frame.dataB)
            else {
                throw BridgeError.invalidFrame("Note On contains invalid 7-bit data")
            }
            return .noteOn(note, velocity: .midi1(velocity), channel: channel)

        case .noteOff:
            guard let note = UInt7(exactly: frame.dataA), let velocity = UInt7(exactly: frame.dataB)
            else {
                throw BridgeError.invalidFrame("Note Off contains invalid 7-bit data")
            }
            return .noteOff(note, velocity: .midi1(velocity), channel: channel)

        case .controlChange:
            guard let controller = UInt7(exactly: frame.dataA),
                let value = UInt7(exactly: frame.dataB)
            else {
                throw BridgeError.invalidFrame("Control Change contains invalid 7-bit data")
            }
            return .cc(controller, value: .midi1(value), channel: channel)

        case .programChange:
            guard let program = UInt7(exactly: frame.dataA) else {
                throw BridgeError.invalidFrame("Program Change contains invalid program data")
            }
            return .programChange(program: program, channel: channel)

        case .pitchBend:
            guard let lsb = UInt7(exactly: frame.dataA), let msb = UInt7(exactly: frame.dataB)
            else {
                throw BridgeError.invalidFrame("Pitch Bend contains invalid 7-bit data")
            }
            let value = UInt14(uInt7Pair: UInt7Pair(msb: msb, lsb: lsb))
            return .pitchBend(value: .midi1(value), channel: channel)

        case .aftertouch:
            guard let amount = UInt7(exactly: frame.dataA) else {
                throw BridgeError.invalidFrame("Aftertouch contains invalid 7-bit data")
            }
            return .pressure(amount: .midi1(amount), channel: channel)

        case .polyAftertouch:
            guard let note = UInt7(exactly: frame.dataA), let amount = UInt7(exactly: frame.dataB)
            else {
                throw BridgeError.invalidFrame("Poly Aftertouch contains invalid 7-bit data")
            }
            return .notePressure(note: note, amount: .midi1(amount), channel: channel)

        case .sysExPassthrough:
            return try midiEvent(forSysExMessage: frame.sysexMessage)
        }
    }

    private static func midiEvent(forSysExMessage message: [UInt8]) throws -> MIDIEvent {
        guard message.first == 0xF0, message.last == 0xF7 else {
            throw BridgeError.invalidFrame("SysEx message must start with F0 and end with F7")
        }

        let payload = Array(message.dropFirst().dropLast())
        guard let typeByte = payload.first else {
            throw BridgeError.invalidFrame("SysEx message is missing a payload")
        }

        if typeByte == 0x7E || typeByte == 0x7F {
            guard payload.count >= 4 else {
                throw BridgeError.invalidFrame("Universal SysEx message is too short")
            }

            guard let universalType = MIDIEvent.UniversalSysExType(rawUInt8Value: typeByte),
                let deviceID = UInt7(exactly: payload[1]),
                let subID1 = UInt7(exactly: payload[2]),
                let subID2 = UInt7(exactly: payload[3])
            else {
                throw BridgeError.invalidFrame(
                    "Universal SysEx message contains invalid header bytes")
            }

            return try .universalSysEx7(
                universalType: universalType,
                deviceID: deviceID,
                subID1: subID1,
                subID2: subID2,
                data: Array(payload.dropFirst(4))
            )
        }

        if let manufacturer = MIDIEvent.SysExManufacturer(sysEx7RawBytes: [typeByte]) {
            return try .sysEx7(
                manufacturer: manufacturer,
                data: Array(payload.dropFirst())
            )
        }

        if payload.count >= 3,
            let manufacturer = MIDIEvent.SysExManufacturer(sysEx7RawBytes: Array(payload.prefix(3)))
        {
            return try .sysEx7(
                manufacturer: manufacturer,
                data: Array(payload.dropFirst(3))
            )
        }

        throw BridgeError.invalidFrame("Unsupported SysEx manufacturer ID")
    }
}

private final class ErrorStore: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var error: Error?

    func record(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }

        if self.error == nil {
            self.error = error
        }
    }
}

final class SerialReader {
    private var fileDescriptor: Int32 = -1
    private var openedDevicePath: String?

    func close() {
        if fileDescriptor >= 0 {
            kernelClose(fileDescriptor)
            fileDescriptor = -1
            openedDevicePath = nil
        }
    }

    func runLoop(
        devicePath: String,
        framer: inout COBSFramer,
        onFrame: (MIDIEventFrame) throws -> Void
    ) throws {
        if fileDescriptor < 0 || openedDevicePath != devicePath {
            try open(devicePath: devicePath)
        }

        while true {
            let ready = try waitForInput()
            if !ready {
                continue
            }

            let consumed = try readAvailableBytes(into: &framer, onFrame: onFrame)
            if consumed == 0 {
                throw SerialReaderError.deviceDisconnected
            }
        }
    }

    private func open(devicePath: String) throws {
        close()

        #if os(Linux)
            let fd = Glibc.open(devicePath, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        #elseif os(macOS)
            let fd = Darwin.open(devicePath, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        #else
            throw BridgeError.serialOpenFailed(
                "Serial access is only implemented on Linux and macOS")
        #endif

        guard fd >= 0 else {
            throw BridgeError.serialOpenFailed("Failed to open \(devicePath): \(lastErrorString())")
        }

        var attributes = termios()
        guard tcgetattr(fd, &attributes) == 0 else {
            kernelClose(fd)
            throw BridgeError.serialConfigurationFailed(
                "tcgetattr failed for \(devicePath): \(lastErrorString())")
        }

        cfmakeraw(&attributes)
        attributes.c_cflag |= UInt(CLOCAL | CREAD)
        attributes.c_cflag &= ~UInt(CSTOPB)
        attributes.c_cflag &= ~UInt(PARENB)
        attributes.c_cflag &= ~UInt(CSIZE)
        attributes.c_cflag |= UInt(CS8)
        attributes.c_cflag &= ~UInt(CRTSCTS)
        attributes.c_iflag &= ~UInt(IXON | IXOFF | IXANY)

        #if os(Linux)
            let baud: speed_t = speed_t(B921600)
        #elseif os(macOS)
            let baud: speed_t = speed_t(B115200)
        #else
            let baud: speed_t = 0
        #endif

        guard cfsetispeed(&attributes, baud) == 0 else {
            kernelClose(fd)
            throw BridgeError.serialConfigurationFailed(
                "Failed to set input baud rate on \(devicePath)")
        }

        guard cfsetospeed(&attributes, baud) == 0 else {
            kernelClose(fd)
            throw BridgeError.serialConfigurationFailed(
                "Failed to set output baud rate on \(devicePath)")
        }

        guard tcsetattr(fd, TCSANOW, &attributes) == 0 else {
            kernelClose(fd)
            throw BridgeError.serialConfigurationFailed(
                "tcsetattr failed for \(devicePath): \(lastErrorString())")
        }

        fileDescriptor = fd
        openedDevicePath = devicePath
    }

    private func kernelClose(_ fd: Int32) {
        #if os(Linux)
            Glibc.close(fd)
        #elseif os(macOS)
            Darwin.close(fd)
        #endif
    }

    private func waitForInput() throws -> Bool {
        #if os(Linux) || os(macOS)
            var pollDescriptor = pollfd(
                fd: fileDescriptor,
                events: Int16(POLLIN | POLLHUP | POLLERR),
                revents: 0
            )

            let result = withUnsafeMutablePointer(to: &pollDescriptor) { pointer in
                pointer.withMemoryRebound(to: pollfd.self, capacity: 1) { reboundPointer in
                    poll(reboundPointer, 1, 1_000)
                }
            }

            if result < 0 {
                if errno == EINTR {
                    return false
                }

                throw BridgeError.serialReadFailed("poll failed: \(lastErrorString())")
            }

            if result == 0 {
                return false
            }

            if (pollDescriptor.revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                throw SerialReaderError.deviceDisconnected
            }

            return true
        #else
            return true
        #endif
    }

    private func readAvailableBytes(
        into framer: inout COBSFramer,
        onFrame: (MIDIEventFrame) throws -> Void
    ) throws -> Int {
        #if os(Linux) || os(macOS)
            var buffer = [UInt8](repeating: 0, count: 512)
            let readCount = buffer.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let baseAddress = rawBuffer.baseAddress else {
                    return 0
                }

                #if os(Linux)
                    return Glibc.read(fileDescriptor, baseAddress, rawBuffer.count)
                #elseif os(macOS)
                    return Darwin.read(fileDescriptor, baseAddress, rawBuffer.count)
                #else
                    return -1
                #endif
            }

            if readCount < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return 1
                }

                throw BridgeError.serialReadFailed("read failed: \(lastErrorString())")
            }

            if readCount == 0 {
                throw SerialReaderError.deviceDisconnected
            }

            let frames = framer.push(bytes: buffer.prefix(readCount))
            for encodedFrame in frames {
                print("Received \(encodedFrame)")
                guard let decodedBytes = try? COBSCoding.decode(encodedFrame) else {
                    print("Failed to decode COBS frame: \(encodedFrame)")
                    continue
                }
                let frame = try MIDIEventFrame(decodedBytes: decodedBytes)
                try onFrame(frame)
            }

            return readCount
        #else
            return 0
        #endif
    }
}

enum SerialReaderError: Error {
    case deviceDisconnected
}
