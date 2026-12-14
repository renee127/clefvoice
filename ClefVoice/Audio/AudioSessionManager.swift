import AVFoundation

/// Configures the shared AVAudioSession.
enum AudioSessionManager {
    /// Mic + speaker (used on the Active Practice screen).
    static func activatePlayAndRecord() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
    }

    /// Speaker only (Interval Library previews; plays even with the silent switch on).
    static func activatePlayback() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }
}

/// Microphone permission helpers.
/// Remember: the app needs `NSMicrophoneUsageDescription` in the target's Info tab (see SETUP.md),
/// otherwise iOS will crash the app the moment it asks for the microphone.
enum MicPermission {
    case undetermined, granted, denied

    static var current: MicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        case .undetermined: return .undetermined
        @unknown default: return .undetermined
        }
    }

    /// Shows the system permission prompt if needed. Returns true if access is granted.
    static func request() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
