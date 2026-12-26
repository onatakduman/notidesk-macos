import Foundation
import AVFoundation

/// A sound the user added (Settings › Notifications › Add Sound…).
struct CustomSound: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    /// Shown in the sound pickers, e.g. the original file name.
    var name: String
    /// File in the container's Library/Sounds folder.
    var fileName: String

    /// Settings key used by the sound pickers.
    var key: String { "custom:\(fileName)" }
}

/// Imports and stores custom notification sounds. macOS only plays notification
/// sounds from the app's Library/Sounds folder, as AIFF, WAV or CAF of at most
/// 30 seconds, so every import is converted to a CAF file there.
enum SoundLibrary {
    static let maxDuration: Double = 30

    enum ImportError: LocalizedError {
        case unreadable, tooLong(Double)

        var errorDescription: String? {
            switch self {
            case .unreadable:
                return String(localized: "This file isn't an audio file Notidesk can read.")
            case .tooLong(let seconds):
                return String(localized: "The sound is \(Int(seconds.rounded())) seconds long. Notification sounds can be at most 30 seconds.")
            }
        }
    }

    static var soundsDirectory: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return library.appendingPathComponent("Sounds", isDirectory: true)
    }

    static func url(for sound: CustomSound) -> URL {
        soundsDirectory.appendingPathComponent(sound.fileName)
    }

    /// Converts an audio file (AIFF, WAV, CAF, MP3, M4A…) to CAF in Library/Sounds.
    static func importSound(from source: URL) throws -> CustomSound {
        let input: AVAudioFile
        do { input = try AVAudioFile(forReading: source) } catch { throw ImportError.unreadable }
        let format = input.processingFormat
        let duration = Double(input.length) / format.sampleRate
        guard duration > 0 else { throw ImportError.unreadable }
        guard duration <= maxDuration else { throw ImportError.tooLong(duration) }

        try FileManager.default.createDirectory(at: soundsDirectory, withIntermediateDirectories: true)
        let fileName = "Notidesk-\(UUID().uuidString).caf"
        let dest = soundsDirectory.appendingPathComponent(fileName)
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let output = try AVAudioFile(forWriting: dest, settings: settings,
                                         commonFormat: format.commonFormat,
                                         interleaved: format.isInterleaved)
            let frames: AVAudioFrameCount = 32_768
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
                throw ImportError.unreadable
            }
            while input.framePosition < input.length {
                try input.read(into: buffer, frameCount: frames)
                if buffer.frameLength == 0 { break }
                try output.write(from: buffer)
            }
        } catch {
            Log.error("Importing a sound failed", error)
            try? FileManager.default.removeItem(at: dest)
            throw ImportError.unreadable
        }
        let name = source.deletingPathExtension().lastPathComponent
        return CustomSound(name: name, fileName: fileName)
    }

    static func delete(_ sound: CustomSound) {
        try? FileManager.default.removeItem(at: url(for: sound))
    }
}
