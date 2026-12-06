import FluidAudio
import WhisperKit

public enum EngineLinkage {
    public static let linkedLibraries: [String] = [
        String(describing: DiarizerManager.self),
        String(describing: WhisperKit.self),
    ]
}

public enum ModelLoading {
    // FluidAudio 0.18.2 の `ModelHub.loadModels` は、読み込みに失敗すると照合済みのモデルを消して固定していない revision から取り直す。ローダーに触る前に呼ぶ
    public static func disableSDKDownloads() {
        ModelHub.offlineMode = true
    }
}
