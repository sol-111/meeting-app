import Foundation
import TranscriptDomain
import Testing

@Suite struct MeetingModelTests {
    @Test(arguments: MeetingModel.allCases)
    func 全モデルがcommithashとSHA256で固定され公開から7日以上(model: MeetingModel) throws {
        let pin = model.pin
        #expect(pin.revision.count == 40)
        #expect(pin.revision.allSatisfy { $0.isHexDigit })
        #expect(pin.files.isEmpty == false)
        #expect(pin.unsafePaths.isEmpty)
        let published = try #require(pin.publishedDate)
        #expect(Date().timeIntervalSince(published) >= 7 * 24 * 60 * 60)
        for file in pin.files {
            #expect(file.sha256.count == 64, "\(file.path)")
            #expect(file.sha256.allSatisfy { $0.isHexDigit }, "\(file.path)")
        }
    }

    @Test func 話者分離の置き場にはFluidAudioのrevisionの印を書く() {
        for model in [MeetingModel.diarizerOffline, .diarizerOnline] {
            #expect(model.pin.markers == [ModelMarker(path: ".fluidaudio-revision", contents: model.pin.revision)], "\(model)")
        }
    }

    @Test func 置き場の外を指すパスは安全でない() {
        for path in ["", "/etc/passwd", "../x", "a/../b", "a//b", "./a", "a/"] {
            #expect(ModelPath.isSafe(path) == false, "\(path)")
        }
        #expect(ModelPath.isSafe("Encoder.mlmodelc/weights/weight.bin"))
    }

    @Test func 固定の中の安全でないパスを全部挙げる() {
        let pin = ModelPin(
            repo: "o/r", revision: "", publishedAt: "", localDirectory: "../d",
            files: [ModelFile(path: "ok", size: 0, sha256: ""), ModelFile(path: "/abs", size: 0, sha256: "")],
            markers: [ModelMarker(path: "a/../m", contents: "")]
        )
        #expect(pin.unsafePaths == ["../d", "/abs", "a/../m"])
    }

    @Test func 落とすURLはrevisionを固定したresolveでパスを要素ごとに符号化する() {
        let rev = String(repeating: "a", count: 40)
        let pin = ModelPin(repo: "o/r", revision: rev, publishedAt: "", localDirectory: "x", files: [])
        #expect(pin.downloadURL(for: ModelFile(path: "m.mlmodelc/model.mil", size: 1, sha256: "")) == "https://huggingface.co/o/r/resolve/\(rev)/m.mlmodelc/model.mil")
        #expect(pin.downloadURL(for: ModelFile(path: "a b/c#d?e", size: 1, sha256: "")) == "https://huggingface.co/o/r/resolve/\(rev)/a%20b/c%23d%3Fe")
    }

    @Test func 公開日はISO8601を小数秒ありなしとも読む() {
        let a = ModelPin(repo: "", revision: "", publishedAt: "2026-09-19T22:27:27.000Z", localDirectory: "", files: [])
        let b = ModelPin(repo: "", revision: "", publishedAt: "2026-09-19T22:27:27Z", localDirectory: "", files: [])
        let c = ModelPin(repo: "", revision: "", publishedAt: "いつか", localDirectory: "", files: [])
        #expect(a.publishedDate != nil)
        #expect(a.publishedDate == b.publishedDate)
        #expect(c.publishedDate == nil)
    }
}

@Suite struct ModelDownloadHostTests {
    @Test func httpsでHuggingFaceとhfcoの下だけを許す() throws {
        for s in ["https://huggingface.co/a", "https://HuggingFace.co/a", "https://hf.co/a", "https://us.aws.cdn.hf.co/a", "https://cas-bridge.xethub.hf.co/a"] {
            #expect(ModelDownloadHost.isAllowed(URL(string: s)), "\(s)")
        }
        for s in ["http://huggingface.co/a", "https://evil.com/a", "https://huggingface.co.evil.com/a", "https://nothf.co/a", "https://hf.co.evil.com/a", "file:///etc/passwd"] {
            #expect(ModelDownloadHost.isAllowed(URL(string: s)) == false, "\(s)")
        }
        #expect(ModelDownloadHost.isAllowed(nil) == false)
    }
}
