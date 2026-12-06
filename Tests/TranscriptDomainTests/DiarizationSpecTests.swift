import TranscriptDomain
import Testing

@Suite struct DiarizationSpecTests {
    @Test func 名前と値をカンマ区切りで読む() throws {
        let spec = try DiarizationSpec("thr=0.7,max=6,zv=1,excl=0")
        #expect(spec.label == "thr=0.7,max=6,zv=1,excl=0")
        #expect(spec.online == false)
        #expect(spec.values == [.threshold: 0.7, .maxSpeakers: 6, .zeroVoteReembed: 1, .exclusive: 0])
        #expect(spec.count(.maxSpeakers) == 6)
        #expect(spec.flag(.zeroVoteReembed) == true)
        #expect(spec.flag(.exclusive) == false)
        #expect(spec.flag(.excludeOverlap) == nil)
        #expect(spec.count(.speakers) == nil)
    }

    @Test func 既定と会議中の印を読む() throws {
        #expect(try DiarizationSpec("default").values.isEmpty)
        let online = try DiarizationSpec("online,thr=0.6")
        #expect(online.online)
        #expect(online.values == [.threshold: 0.6])
    }

    @Test func 知らない名前と数でない値は止める() {
        #expect(throws: DiarizationSpec.Failure.unreadable("speed=2")) { try DiarizationSpec("thr=0.6,speed=2") }
        #expect(throws: DiarizationSpec.Failure.unreadable("thr=high")) { try DiarizationSpec("thr=high") }
        #expect(throws: DiarizationSpec.Failure.unreadable("thr")) { try DiarizationSpec("thr") }
        #expect(throws: DiarizationSpec.Failure.unreadable("thr=nan")) { try DiarizationSpec("thr=nan") }
        #expect(throws: DiarizationSpec.Failure.unreadable("thr=0.6=1")) { try DiarizationSpec("thr=0.6=1") }
    }

    @Test func 音声の処理をやり直す値だけが使い回しの鍵を変える() throws {
        let base = try DiarizationSpec("default")
        #expect(try DiarizationSpec("thr=0.8,num=3,zv=1").prepareKey == base.prepareKey)
        #expect(try DiarizationSpec("minseg=0.5").prepareKey != base.prepareKey)
        #expect(try DiarizationSpec("step=0.1").prepareKey != DiarizationSpec("exov=0").prepareKey)
        #expect(DiarizationSpec.Key.allCases.filter(\.needsPrepare) == [.step, .minSegment, .excludeOverlap])
    }

    @Test func 採る設定は話者数を指定せず読める形で持つ() throws {
        let adopted = try DiarizationSpec(DiarizationSpec.adoptedOffline)
        #expect(adopted.values == [.minSegment: 0.5, .zeroVoteReembed: 1])
        #expect(adopted.online == false)
        #expect(try DiarizationSpec(DiarizationSpec.adoptedOnline).online)
        #expect(try DiarizationSpec(DiarizationSpec.adoptedOnline).values.isEmpty)
    }
}
