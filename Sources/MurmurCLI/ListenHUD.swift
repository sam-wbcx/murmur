import AppKit
import MurmurDesign
import MurmurHUD

/// The app's listening pill, shown at the top of the screen while
/// `murmur-cli listen` records and transcribes. Reads the HUD style, colour
/// theme and paste animation from the app's defaults domain so it matches
/// the app's pill.
@MainActor
final class ListenHUD {
    private let state = AppState()
    private let overlay: RecordingOverlay
    private var clockTimer: Timer?

    init(defaults: UserDefaults) {
        NSApplication.shared.setActivationPolicy(.accessory)
        state.activeDictationMode = .batch
        state.phase = .idle
        overlay = RecordingOverlay(state: state, defaults: defaults)
    }

    func showRecording() {
        let recordingStart = Date()
        state.resetLevels()
        state.elapsedSeconds = 0
        state.phase = .recording
        clockTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.state.elapsedSeconds = Date().timeIntervalSince(recordingStart)
            }
        }
    }

    func pushLevel(_ level: Float) {
        state.pushLevel(level)
    }

    func showTranscribing() {
        clockTimer?.invalidate()
        clockTimer = nil
        state.phase = .transcribing
    }

    func showPolishing() {
        state.phase = .polishing
    }

    /// Plays the paste animation and waits for the pill to fade out.
    func finish() async {
        state.lastNotice = nil
        state.lastPasted = true
        state.phase = .ready
        try? await Task.sleep(for: .seconds(PasteAnimation.duration))
    }
}
