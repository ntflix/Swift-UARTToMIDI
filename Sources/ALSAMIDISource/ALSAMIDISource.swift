import ArgumentParser
import Foundation

@main
struct ALSAMIDISource: ParsableCommand {
    static let clientName = "ESP-NOW Bridge"

    static let configuration = CommandConfiguration(
        abstract:
            "Read COBS-framed MIDI events from a CDC-ACM device and inject them into the ALSA sequencer."
    )

    @Option(name: .long, help: "CDC-ACM device path.")
    var device: String = "/dev/ttyACM0"

    mutating func run() throws {
        let runner = try BridgeRunner(devicePath: device, clientName: Self.clientName)

        do {
            try runner.run()
        } catch {
            FileHandle.standardError.write(
                ("ALSAMIDISource: \(error)\n").data(using: .utf8) ?? Data())
            throw error
        }
    }
}
