import ComposableArchitecture
import Foundation
import MeetingDomain
@testable import MeetingFeature
import Testing

@MainActor
@Suite struct ChannelFeatureTests {
    func summary(_ id: String, tags: [String], title: String? = nil) -> MeetingSummary {
        var meta = MeetingMeta(id: id, setup: MeetingSetup(scene: .web, tags: tags), startedAt: Date(timeIntervalSince1970: 0))
        meta.title = title
        return MeetingSummary(meta: meta, hasAudio: false)
    }

    @Test func チャンネルはすべてとタグなしとタグを数付きで並べ選んだチャンネルと題で一覧を絞る() {
        let meetings = [summary("a", tags: ["案件B", "定例"], title: "B 社定例"), summary("b", tags: []), summary("c", tags: ["案件B"], title: "見積もり")]
        let items = MeetingChannels.items(meetings)
        #expect(items.first == MeetingChannelItem(channel: .all, count: 3))
        #expect(items.contains(MeetingChannelItem(channel: .untagged, count: 1)))
        #expect(items.contains(MeetingChannelItem(channel: .tag("案件B"), count: 2)))
        #expect(MeetingChannels.items([summary("x", tags: ["t"])]).map(\.channel) == [.all, .tag("t")])
        #expect(MeetingChannels.listed(meetings, channel: .tag("案件B"), title: "").map(\.id) == ["a", "c"])
        #expect(MeetingChannels.listed(meetings, channel: .tag("案件B"), title: " 定例  b ").map(\.id) == ["a"])
        #expect(MeetingChannels.listed(meetings, channel: .untagged, title: "").map(\.id) == ["b"])
        #expect(MeetingChannels.settle(.tag("消えた"), in: meetings) == .all)
    }

    @Test func チャンネルを選ぶと一覧が絞られ消えたら全部に戻す() async {
        var state = MeetingFeature.State()
        state.meetings = [summary("a", tags: ["案件B"]), summary("b", tags: [])]
        let store = TestStore(initialState: state) { MeetingFeature() }
        await store.send(.channelSelected(.tag("案件B"))) { $0.channel = .tag("案件B") }
        #expect(store.state.listedMeetings.map(\.id) == ["a"])
        await store.send(.titleFilterChanged("x")) { $0.titleFilter = "x" }
        #expect(store.state.listedMeetings.isEmpty)
        await store.send(.channelSelected(.tag("無い"))) { $0.channel = .all }
        await store.send(.setupExpandedChanged(false)) { $0.setupExpanded = false }
        await store.send(.channelSelected(.tag("案件B"))) { $0.channel = .tag("案件B") }
        await store.send(.meetingsLoaded([summary("b", tags: [])])) {
            $0.meetings = [self.summary("b", tags: [])]
            $0.channel = .all
        }
    }
}
