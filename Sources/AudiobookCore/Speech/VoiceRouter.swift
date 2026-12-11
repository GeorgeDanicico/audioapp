import Foundation

/// Sends each paragraph to the synthesizer of its voice: Kokoro voices (`kokoro.…`) to `kokoro`, every other
/// voice (Apple identifiers, and nil for books queued before Kokoro existed) to `apple`.
public final class VoiceRouter: ParagraphSynthesizing {
    private let apple: any ParagraphSynthesizing
    private let kokoro: any ParagraphSynthesizing

    public init(apple: any ParagraphSynthesizing, kokoro: any ParagraphSynthesizing) {
        self.apple = apple
        self.kokoro = kokoro
    }

    /// Apple voices through `SpeechRenderer`, Kokoro voices through `KokoroRenderer` on the shared engine.
    @MainActor
    public convenience init() {
        self.init(apple: SpeechRenderer(), kokoro: KokoroRenderer())
    }

    public func render(_ paragraph: CleanedParagraph, settings: RenderSettings,
                       to fileURL: URL) async throws -> ParagraphAudio {
        let synthesizer = KokoroVoices.isKokoro(settings.voiceIdentifier) ? kokoro : apple
        return try await synthesizer.render(paragraph, settings: settings, to: fileURL)
    }
}
