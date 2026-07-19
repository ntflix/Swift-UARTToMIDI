import ArgumentParser
import Foundation

@main
struct ALSAMIDISource: ParsableCommand {
    static let clientName = "ESP-NOW Bridge"
    static let defaultDevicePath = "/dev/ttyACM0"

    static let configuration = CommandConfiguration(
        abstract:
            "Read COBS-framed MIDI events from one or more CDC-ACM devices and inject them into the ALSA sequencer."
    )

    @Option(name: .long, help: "CDC-ACM device path. Repeat this option to read multiple devices.")
    var devices: [String] = []

    static func resolvedDevicePaths(from devicePaths: [String]) -> [String] {
        devicePaths.isEmpty ? [defaultDevicePath] : devicePaths
    }

    mutating func run() throws {
        let runner = try BridgeRunner(
            devicePaths: Self.resolvedDevicePaths(from: devices),
            clientName: Self.clientName
        )

        do {
            try runner.run()
        } catch {
            FileHandle.standardError.write(
                ("ALSAMIDISource: \(error)\n").data(using: .utf8) ?? Data())
            throw error
        }
    }
}
