# bakupu Meeting

会議の録音・文字起こし・助言の Mac アプリ。bakupu HQ のリポから Meeting に要る部分だけを切り出したソース。

## 必要なもの

- macOS 26 以降、Swift 6.2 以降（Xcode 26）
- 会議の助言を使うなら `claude` CLI（Claude Code）

## ビルド

```sh
make meeting-app   # dist/Meeting.app を作る（ad-hoc 署名）
make meeting-run   # 作って開く
make test          # テスト
```

マイクとシステムオーディオ録音の許可は、初めて録るときに聞かれる。
設計の背景は `docs/decisions/` の会議の文書にある。
