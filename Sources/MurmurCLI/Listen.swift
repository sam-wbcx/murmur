import ArgumentParser
import Foundation
import MurmurKit

/// Records from the microphone until Enter (or EOF), then writes the
/// transcript to stdout. Status goes to stderr so stdout stays pipeable.
struct Listen: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "listen",
        abstract: "Record from the microphone, then print the transcript.",
        discussion: """
        Recording starts immediately. Press Enter or Ctrl-D to stop and \
        transcribe; press Ctrl-C to cancel without output. Shows the Murmur \
        app's listening pill at the top of the screen and uses the app's \
        settings (speech model, input device, custom words, polish, HUD style).
        """
    )

    @Option(name: [.customShort("m"), .long],
            help: "WhisperKit model identifier. Default: the app's selected model.")
    var model: String?

    @Option(name: .long,
            help: "Language code (en, zh, ja, …) or 'auto' to detect. Default: en, as in the app.")
    var language: String = "en"

    @Flag(name: [.customShort("v"), .long],
          help: "Verbose progress (model load, timings) on stderr.")
    var verbose: Bool = false

    func run() async throws {
        let settings = AppSettings.load()
        let modelID = model ?? settings.speechModel
        let pinnedLanguage = language == "auto" ? nil : language

        guard await AudioRecorder.requestPermission() else {
            throw ValidationError(
                "Microphone permission denied. Allow your terminal in System Settings → Privacy & Security → Microphone."
            )
        }

        if !WhisperKitEngine.hasCompleteLocalCache(for: modelID) {
            err("◇ speech model '\(modelID)' isn't downloaded yet; downloading while you speak…")
        }
        let engineLoad = Task { try await WhisperKitEngine(model: modelID) }
        let polishEngine = settings.makePolishEngine()
        if polishEngine != nil && !verbose {
            LlamaCppPolishEngine.silenceLogs()
        }
        let polishWarmup = polishEngine.map { engine in Task { try? await engine.warm() } }

        let hud = await ListenHUD(defaults: settings.defaults)
        let recorder = AudioRecorder()
        recorder.levelHandler = { level in
            MainActor.assumeIsolated { hud.pushLevel(level) }
        }
        let recordingURL = try recorder.start(inputDeviceUID: settings.inputDeviceUID)
        await hud.showRecording()
        let interruptWatcher = cancelOnInterrupt(recorder: recorder, recordingURL: recordingURL)
        defer {
            interruptWatcher.cancel()
            try? FileManager.default.removeItem(at: recordingURL)
        }

        err("● Recording — press Enter to stop, Ctrl-C to cancel.")
        await waitForEnterOrEndOfInput()
        _ = recorder.stop()
        await hud.showTranscribing()
        err("◇ Transcribing…")

        let engine = try await engineLoad.value
        let result = try await engine.transcribe(
            audioFile: recordingURL,
            language: pinnedLanguage,
            customWords: settings.customWords
        )
        let transcript = TranscriptSanitizer.sanitize(result.text)
        guard !transcript.isEmpty else {
            err("No speech detected.")
            await polishWarmup?.value
            throw ExitCode.failure
        }

        if polishEngine != nil {
            await hud.showPolishing()
        }
        let polished = await PolishPipeline.polish(
            transcript,
            engine: polishEngine,
            regexEnabled: settings.regexPolishEnabled,
            context: PolishContext(
                language: pinnedLanguage,
                timestamp: Date(),
                systemInstructions: settings.polishSystemPrompt
            )
        )
        print(polished.text)
        fflush(stdout)

        if verbose {
            err("  model=\(modelID) audio=\(fmt(result.audioSeconds, 2))s wall=\(fmt(result.wallSeconds, 2))s"
                + " polish=\(polished.llmMillis.map { "\($0)ms" } ?? "regex-only")")
        }
        await hud.finish()
    }
}

/// The subset of the Murmur app's preferences that shape a dictation,
/// read from the app's defaults domain so the CLI matches its output.
struct AppSettings {
    static let appDefaultsDomain = "com.jackammon.murmur"

    let defaults: UserDefaults
    let speechModel: String
    let inputDeviceUID: String?
    let customWords: String?
    let polishEngineKind: PolishEngineKind
    let regexPolishEnabled: Bool
    let polishSystemPrompt: String?

    static func load() -> AppSettings {
        let defaults = UserDefaults(suiteName: appDefaultsDomain) ?? .standard
        let customPrompt = defaults.string(forKey: "polishSystemPrompt")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AppSettings(
            defaults: defaults,
            speechModel: defaults.string(forKey: "model") ?? "medium",
            inputDeviceUID: defaults.string(forKey: "inputDeviceUID"),
            customWords: defaults.string(forKey: "customWords"),
            polishEngineKind: PolishEngineKind(rawValue: defaults.string(forKey: "polishEngine") ?? "off") ?? .off,
            regexPolishEnabled: defaults.object(forKey: "polishText") as? Bool ?? true,
            polishSystemPrompt: (customPrompt?.isEmpty ?? true) ? nil : customPrompt
        )
    }

    func makePolishEngine() -> LlamaCppPolishEngine? {
        switch polishEngineKind {
        case .off:
            return nil
        case .llamaCpp:
            guard PolishModelCatalog.isInstalled() else {
                err("◇ LLM polish is enabled but its model isn't downloaded; using regex cleanup only.")
                return nil
            }
            return LlamaCppPolishEngine(modelPath: PolishModelCatalog.localURL)
        }
    }
}

/// Resumes when stdin yields a line or reaches EOF (Enter or Ctrl-D).
private func waitForEnterOrEndOfInput() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        Thread.detachNewThread {
            _ = readLine()
            continuation.resume()
        }
    }
}

/// Replaces the default SIGINT behaviour so Ctrl-C discards the recording
/// and exits with status 130 instead of leaving a temp WAV behind. Uses
/// `_exit` because llama.cpp's static destructors assert if Metal resources
/// are still live, which they are while the polish model is loading.
private func cancelOnInterrupt(recorder: AudioRecorder, recordingURL: URL) -> DispatchSourceSignal {
    signal(SIGINT, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    source.setEventHandler {
        recorder.cancel()
        try? FileManager.default.removeItem(at: recordingURL)
        err("\nCancelled.")
        _exit(130)
    }
    source.resume()
    return source
}
