import Testing

@testable import ALSAMIDISource

@Test func cobsRoundTripsThroughZeros() throws {
    let payload: [UInt8] = [0x11, 0x00, 0x22, 0x33, 0x00, 0x44]

    let encoded = COBSCoding.encode(payload)
    let decoded = try COBSCoding.decode(encoded)

    #expect(decoded == payload)
}

@Test func midiEventFrameParsesAndSerializesSysExPayloads() throws {
    let frame = MIDIEventFrame(
        sourceMAC: MACAddress(0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF),
        midiChannel: 2,
        eventType: .sysExPassthrough,
        dataA: 0x01,
        dataB: 0x02,
        sysexBody: [0x7D, 0x10, 0x20]
    )

    let decoded = try MIDIEventFrame(decodedBytes: frame.rawBytes())

    #expect(decoded == frame)
    #expect(decoded.sysexMessage == [0xF0, 0x7D, 0x10, 0x20, 0xF7])
}

@Test func midiEventFrameRejectsShortPayloads() {
    #expect(throws: BridgeError.self) {
        _ = try MIDIEventFrame(decodedBytes: [0x00, 0x01, 0x02])
    }
}

@Test func resolvedDevicePathsUsesDefaultWhenNoneProvided() {
    #expect(ALSAMIDISource.resolvedDevicePaths(from: []) == ["/dev/ttyACM0"])
}

@Test func resolvedDevicePathsPreservesExplicitDevices() {
    #expect(
        ALSAMIDISource.resolvedDevicePaths(from: ["/dev/usbA", "/dev/usbB"]) == [
            "/dev/usbA", "/dev/usbB",
        ]
    )
}
