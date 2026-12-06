@testable import MeetingFeature
import Testing

@Suite struct TagMenuTests {
    @Test func 候補が無いときは押しても下を押しても開いたままにしない() {
        var menu = TagMenu()
        menu.clicked(.field, count: 0)
        #expect(menu.open == false)
        let handled1 = menu.arrow(1, count: 0, composing: false)
        #expect(handled1 == false)
        #expect(menu.open == false)
        #expect(menu.shows(focused: true, count: 3) == false)
    }

    @Test func 候補が無くなったら閉じ後で候補が戻っても勝手に開かない() {
        var menu = TagMenu()
        menu.clicked(.field, count: 2)
        #expect(menu.shows(focused: true, count: 2))
        menu.optionsChanged(count: 0)
        #expect(menu.shows(focused: true, count: 2) == false)
    }

    @Test func 字を消しても押して開いた一覧は閉じず字を足すと開く() {
        var menu = TagMenu()
        menu.clicked(.field, count: 3)
        menu.textChanged("", count: 3)
        #expect(menu.open)
        menu.close()
        menu.textChanged("", count: 3)
        #expect(menu.open == false)
        menu.textChanged("案", count: 1)
        #expect(menu.open)
    }

    @Test func 欄と一覧の外を押すと閉じ一覧の中を押しても閉じない() {
        var menu = TagMenu()
        menu.clicked(.field, count: 2)
        menu.clicked(.list, count: 2)
        #expect(menu.open)
        menu.clicked(.outside, count: 2)
        #expect(menu.open == false)
    }

    @Test func 上下で選び端で止まりEscで閉じる() {
        var menu = TagMenu()
        let handled2 = menu.arrow(-1, count: 3, composing: false)
        #expect(handled2 == false)
        let handled3 = menu.arrow(1, count: 3, composing: false)
        #expect(handled3)
        #expect(menu.open && menu.highlighted == nil)
        _ = menu.arrow(1, count: 3, composing: false)
        #expect(menu.highlighted == 0)
        _ = menu.arrow(-1, count: 3, composing: false)
        #expect(menu.highlighted == 0)
        for _ in 0..<5 { _ = menu.arrow(1, count: 3, composing: false) }
        #expect(menu.highlighted == 2)
        menu.textChanged("a", count: 3)
        #expect(menu.highlighted == nil)
        let handled4 = menu.escape(count: 3, composing: false)
        #expect(handled4)
        #expect(menu.open == false)
        let handled5 = menu.escape(count: 3, composing: false)
        #expect(handled5 == false)
    }

    @Test func 変換中の上下とEscは入力メソッドに渡す() {
        var menu = TagMenu()
        menu.clicked(.field, count: 3)
        let handled6 = menu.arrow(1, count: 3, composing: true)
        #expect(handled6 == false)
        let handled7 = menu.arrow(-1, count: 3, composing: true)
        #expect(handled7 == false)
        let handled8 = menu.escape(count: 3, composing: true)
        #expect(handled8 == false)
        #expect(menu.open && menu.highlighted == nil)
    }
}
