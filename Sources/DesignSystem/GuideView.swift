import Foundation
import SwiftUI

/// 使い方の本文（アプリごとに同梱する Markdown）。`# <id> <見出し>` で項目を分け、本文は段落・箇条書き・番号つきの行だけを使う
public struct GuideDocument: Equatable, Sendable {
    public struct Section: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var blocks: [Block]

        public init(id: String, title: String, blocks: [Block]) {
            self.id = id
            self.title = title
            self.blocks = blocks
        }
    }

    public enum Block: Equatable, Sendable {
        case paragraph(String)
        case bullet(String)
        case numbered(Int, String)
    }

    public var sections: [Section]

    public init(sections: [Section]) {
        self.sections = sections
    }

    public static func parse(_ text: String) -> GuideDocument {
        var sections: [Section] = []
        var paragraph: [String] = []
        func flush() {
            guard !paragraph.isEmpty, !sections.isEmpty else { paragraph = []; return }
            sections[sections.count - 1].blocks.append(.paragraph(paragraph.joined()))
            paragraph = []
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") {
                flush()
                let rest = line.dropFirst(2).split(separator: " ", maxSplits: 1)
                sections.append(Section(id: String(rest.first ?? ""), title: rest.count > 1 ? String(rest[1]) : "", blocks: []))
            } else if line.isEmpty {
                flush()
            } else if line.hasPrefix("- ") {
                flush()
                if !sections.isEmpty { sections[sections.count - 1].blocks.append(.bullet(String(line.dropFirst(2)))) }
            } else if let dot = line.firstIndex(of: "."), let number = Int(line[..<dot]), line[line.index(after: dot)...].hasPrefix(" ") {
                flush()
                if !sections.isEmpty {
                    sections[sections.count - 1].blocks.append(.numbered(number, String(line[line.index(dot, offsetBy: 2)...])))
                }
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return GuideDocument(sections: sections)
    }

    /// `Bundle.module` などに同梱した本文を読む。読めなければ空（窓に「読めませんでした」と出す）
    public static func load(_ url: URL?) -> GuideDocument {
        guard let url, let data = FileManager.default.contents(atPath: url.path) else { return GuideDocument(sections: []) }
        return parse(String(decoding: data, as: UTF8.self))
    }

    public func section(_ topic: GuideTopic) -> Section? {
        sections.first { $0.id == topic.rawValue }
    }
}

/// 使い方の窓。左に項目、右に本文
public struct GuideView: View {
    @Bindable var navigation: GuideNavigation
    let document: GuideDocument
    let topics: [GuideTopic]

    public init(navigation: GuideNavigation, document: GuideDocument, topics: [GuideTopic]) {
        self.navigation = navigation
        self.document = document
        self.topics = topics
    }

    public var body: some View {
        NavigationSplitView {
            List(topics, id: \.self, selection: Binding(get: { navigation.topic }, set: { if let topic = $0 { navigation.topic = topic } })) { topic in
                Text(document.section(topic)?.title ?? topic.rawValue)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            ScrollView {
                if let section = document.section(navigation.topic) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.title).font(.title2.bold())
                        ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                            blockView(block)
                        }
                    }
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(MeetingTheme.spacing * 2)
                } else {
                    Text("使い方を読めませんでした").foregroundStyle(.secondary).padding()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func blockView(_ block: GuideDocument.Block) -> some View {
        switch block {
        case let .paragraph(text):
            Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        case let .bullet(text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•")
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
        case let .numbered(number, text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number).").monospacedDigit()
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 太字・コードなど行の中の Markdown だけを効かせる（読めなければそのままの文）
    static func inline(_ text: String) -> AttributedString {
        do {
            return try AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        } catch {
            return AttributedString(text)
        }
    }
}
