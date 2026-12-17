import Foundation

struct LocalASRModelSpec: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let sizeLabel: String
    let bytes: Int64
    let archiveName: String
    let downloadURL: URL
    let recommended: Bool

    static let runtimeArchiveName = "sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts.tar.bz2"
    static let runtimeBytes: Int64 = 20_241_643
    static let runtimeURL = URL(
        string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.3/sherpa-onnx-v2.0.3-osx-arm64-shared-no-tts.tar.bz2"
    )!

    static let catalog: [Self] = [
        Self(
            id: "sense-voice-int8",
            name: "SenseVoice INT8 (zh / en / yue)",
            sizeLabel: "158 MB",
            bytes: 165_783_878,
            archiveName: "sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2",
            downloadURL: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2025-09-09.tar.bz2")!,
            recommended: true
        ),
        Self(
            id: "whisper-tiny",
            name: "Whisper Tiny (Multilingual)",
            sizeLabel: "111 MB",
            bytes: 116_204_861,
            archiveName: "sherpa-onnx-whisper-tiny.tar.bz2",
            downloadURL: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2")!,
            recommended: false
        ),
        Self(
            id: "whisper-base",
            name: "Whisper Base (Multilingual)",
            sizeLabel: "198 MB",
            bytes: 207_557_382,
            archiveName: "sherpa-onnx-whisper-base.tar.bz2",
            downloadURL: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-base.tar.bz2")!,
            recommended: false
        ),
    ]
}
