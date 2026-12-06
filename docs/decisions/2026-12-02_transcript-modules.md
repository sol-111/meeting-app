# 文字起こしを会議から切り出す（TranscriptDomain・TranscriptEngine）

> 状態: 決定（2026-12-02）。段 1〜3 は済み（#263・#264・#265）。

利用者の要望（2026-12-02）「文字起こしなど切り出せるものはモジュールに切り出しておきたい」。いまの会議のアプリ Meeting（`2026-11-26_meeting-app.md`）は、文字起こしの形・録音と認識・議事録と Claude の段・会議の記録が `MeetingDomain`（純ロジック約 50 ファイル）と `MeetingEngine`（約 25 ファイル）に混ざっている。HQ 本体やほかのアプリが文字起こしを使おうとすると、会議の記録・議事録・助言まで一緒に入る。

目的は、HQ 本体やほかのアプリから文字起こしをそのまま使えるようにすること。振る舞いは変えない。使い手の無い抽象（プロトコルの層を足すだけ）は足さない。

## いまの形（2026-12-02、f1c99f7）

- `MeetingDomain` の中で、発言の形（`Utterance`・`SpeakerLabel`・`Channel`）とそれだけを使う純ロジック（回り込みの除去・WebVTT・Whisper の結果の整列・話者の割り当て・誤り率の採点）は、会議の記録（`MeetingMeta`）・議事録（`Minutes`）・助言（`Advisor*`）に依存していない。逆に会議の記録と議事録がこれらを使う
- `MeetingEngine` の ②（会議の後のかけ直し。VAD・Whisper・話者分離）は `FinalizeSteps`・`LiveFinalizeSteps`・`DiarizationConfig` と、モデルの置き場 `ModelStore`。これを使う順番待ち（`FinalizeQueue`）だけが会議の置き場（`MeetingStore`）と記録（`FinalizeState`）を知る
- ①（会議中の認識。`LiveRecognizer`）は録音の部品（`ChannelRecorder` の `TimedSamples`）と組になっている。録音（`ProcessTap`・`AudioSources`・`ChannelRecorder`・`DeviceRecovery`・`AudioDevices`）と会議の検出（`MeetingAppWatch`）は会議のアプリの事情（相手の音の取り込み・トラックごとのファイル）を持つ
- `OnDeviceSpeech` は Apple の端末内の認識（`SpeechTranscriber`）の準備とファイルの文字起こしだけを持つ、HQ を知らない target。HQ の声の入力（`MacServices` の `SpeechInput`）と会議の ①・検証用の CLI が使う。依存は無い
- `Packages/` は「HQ を知らない部品の別パッケージ。依存を持たせない」（いまは `BakupuMascot`）。WhisperKit・FluidAudio を使う部品は、この決まりとぶつかる

## 決めたこと

### target を 2 つ足す（ルートの `Package.swift` の中）

| ターゲット | 持つもの | 依存 |
|---|---|---|
| `TranscriptDomain`（新） | 文字起こしの形と純ロジック。`Transcript.swift`（`Channel`・`MeetingScene`・`SpeakerLabel`・`SpeakerNaming`・`Utterance`・`TranscriptLog`）・`SpeakerNames`・`TextFold`・`EchoFilter`・`EchoGate`・`Scoring`・`TranscriptScoring`・`WebVTT`・`FinalTranscript`・`TimedParagraphs`・`DiarizationSpec`・`RecognitionLag`。2 段目で `MeetingLanguage`・`FinalizeFailure`・`MeetingModel`（とピンの生成物） | なし（Foundation だけ） |
| `TranscriptEngine`（新。2 段目） | 音声ファイルを文字と話者にする ②: `FinalizeSteps`・`FinalizePass`・`LiveFinalizeSteps`・`DiarizationConfig`・`ModelLoading`・`EngineLinkage`、モデルの置き場 `ModelStore` | `TranscriptDomain`・`AppLogging`・WhisperKit・FluidAudio |

- 依存の向き: `MeetingDomain` → `TranscriptDomain`、`MeetingEngine` → `TranscriptEngine` → `TranscriptDomain`。逆向き（文字起こしが会議を知る）は無い。HQ の target も `TranscriptDomain` を使ってよい（`MEETING_APP_ONLY` に入れない）
- 名前は移すだけで変えない（`MeetingScene`・`MeetingLanguage`・`MeetingModel` など、会議の名前の付いた型も）。名前を変えると会議の記録の JSON の読み書きを確かめ直すことになり、移す PR が振る舞いを変えないと言いにくくなる。名前を直すなら別の PR にする
- `@_exported import` は使わない。使う側のファイルに `import TranscriptDomain` を足し、`Package.swift` の依存も足す（`2026-11-16_claude-cli-kit.md` と同じ）
- `internal` だったもので会議の側から使うものだけ `public` にする。テストは `TranscriptDomainTests`・`TranscriptEngineTests` に分け、移したファイルのテストと、そのテストが使う種を固定した乱数（`SplitMix`）も写す

### 置き場: ルートの target（`Packages/` にはしない）

| 案 | 良いところ | 困るところ |
|---|---|---|
| A. ルートの `Package.swift` の target。HQ を知らないことは `make lint` の許可リスト（`STANDALONE`）で止める（選んだ） | `ClaudeCLIDomain`・`ClaudeCLIKit`・`OnDeviceSpeech` と同じ形。lock（`Package.resolved`）と 7 日の待機は今のまま 1 つ | HQ を知らないことはコンパイラでなく lint が守る |
| B. `Packages/Transcript/` の別パッケージ。WhisperKit を使う側のために `Packages/` の「依存を持たせない」を変える | パッケージの境界をコンパイラが守る | 別パッケージに外部の依存を持たせると、`swift test --package-path` が作る `Package.resolved` が 2 つになり、7 日の待機の検査（`scripts/check-spm-age.mjs`）と lock の読み合わせも 2 か所になる。純の側だけを `Packages/` に出すと、文字起こしの部品が 2 か所に分かれる |
| C. 切り出さず、`MeetingDomain` の中でファイルの置き場（フォルダ）だけ分ける | 差分が小さい | ほかのアプリが使うと会議の記録・議事録・助言まで入る。目的を満たさない |

`Packages/` の「依存を持たせない」は変えない。2 つ目のアプリが別のリポから使うときに、`Packages/` か別のリポへ出すことを考える（`ClaudeCLIKit` と同じ判断）。

### `OnDeviceSpeech` は今のまま分けておく

`TranscriptEngine` に入れると、HQ の声の入力（`MacServices`）が WhisperKit と FluidAudio をリンクすることになる。HQ の声の入力が要るのは Apple の端末内の認識だけなので、軽い `OnDeviceSpeech` を別に残す。`TranscriptEngine` は今は `OnDeviceSpeech` に依存しない（① を移さないため）。

### lint で止める新しい決まり（`scripts/lib/module-deps.mjs`）

- `STANDALONE` に `TranscriptDomain: []`・`TranscriptDomainTests: [TranscriptDomain]`・`TranscriptEngine: [TranscriptDomain, AppLogging, WhisperKit, FluidAudio]`・`TranscriptEngineTests` を足す。文字起こしの target は会議（`Meeting*`）にも HQ にも依存できない
- `SDK_USERS`（WhisperKit・FluidAudio に依存してよい target）を `TranscriptEngine` と検証用の CLI（`hq-meeting-probe`）だけにする。`MeetingEngine` は SDK を直に使わなくなる
- カバレッジは純ロジックとエンジンとして測る（`scripts/lib/coverage.mjs` の `MEASURED_TARGETS`）。下限は移したあとに測った値にする（`scripts/coverage-floor.json`）。ファイルが減った `MeetingDomain`・`MeetingEngine` の割合が下がったら、その値まで下限を手で下げ、PR に書く

## 移す順

1 段ごとに別の PR にする。各 PR で `make test`・`make lint`・`make coverage` を通し、`make meeting-app` と HQ の `make app` がビルドできることを確かめる。

| 段 | 移すもの | PR |
|---|---|---|
| 1 | この文書 | #263 |
| 2 | `TranscriptDomain` を作り、上の表の純ロジックとテストを `MeetingDomain` から移す | #264 |
| 3 | `TranscriptEngine` を作り、② とモデルの置き場を `MeetingEngine` から移す。`MeetingLanguage`・`FinalizeFailure`・`MeetingModel` を `TranscriptDomain` へ移す（言語の文の決まり `writingRule` など議事録の事情は `MeetingDomain` の extension に残す）。`FinalizeQueue.slice` は `FinalizePass` へ移す（Whisper に渡す 16 kHz を `FinalizePass.sampleRate` に持つ。録音の `ChannelRecorder.sampleRate` と同じ値） | #265 |

途中で移す価値が低い・危ないと分かった段は止め、この表に「移さない（理由）」と書く。

### 移したあとの確かめ（2026-12-03）

- ② を本物のモデルで流した（`make test-live` の `TranscriptLiveTests`。HQ の置き場の固定済みのモデル）。`say` の 3 声（Kyoko・Eddy・Grandma）の 6 発言を、自分（1 声）と相手（2 声）の 2 本に分けた約 33 秒の音声。読み込み 150 秒（初回。ほかのビルドと同居）、② は 8.9 秒。行は 6（自分 2・相手 4）。文字の誤り率は自分 9.1%・相手 11.8%（多くは「十二月」→「12月」の表記。誤りは「十五日」→「11日」の 1 か所）。相手の 2 声は番号 1・2 に分かれ、4 行とも声と番号が合った
- `TranscriptEngine` のテストを足した（偽の段で `FinalizePass` の束ね方・進み具合・取り消し・失敗、`slice` の端、`DiarizationConfig` の鍵ごとの写し、`LiveFinalizeSteps` のモデルが無いとき・読み込む前・音声の読み直し）。カバレッジは 55.5% → 69.3%（残りはモデルを読む行）
- `WebVTT` を種を固定した乱択の入力と、書いて読む往復で確かめた。`WebVTT.seconds` が `00:nan`・`00:inf`・`00:-1.0`・`-1:00.0` を時刻として通していたので止めた（外の文字起こしの `ExternalTranscript` は前から止めていた）

## 移さないもの

| もの | 理由 |
|---|---|
| 録音（`ProcessTap`・`AudioSources`・`ChannelRecorder`・`DeviceRecovery`・`AudioDevices`）・会議の検出（`MeetingAppWatch`） | 会議のアプリの事情（相手の音の取り込み・会議のアプリの判定・トラックごとのファイル）を持つ。HQ にもほかのアプリにも使い手が無い |
| ①（`LiveRecognizer`） | 録音の部品（`TimedSamples`・`PCMConversion`）と組。HQ の声の入力は `MacServices` の `SpeechInput` で同じことをしており、2 つ目の使い手が無い。使い手が出たら録音の部品の値と一緒に移す |
| 辞書（`Glossary`・`GlossaryReplace`・`PersonNames`） | 適用の範囲を会議のタグ（`MeetingTags`）で決め、人の名前の直しが議事録と週報（`Minutes`・`WeeklyReport`）に掛かる。分けるには型を割る必要がある |
| 外の文字起こし（`ExternalTranscript`・`ExternalAlignment`） | 読み込んだ字幕から会議の記録（`MeetingMeta`・`MeetingSetup`）を作り、取り込み（`AudioImport`）と一体。字幕を読む部分だけを出すには型を割る必要がある |
| 議事録・Claude の段（`Minutes*`・`AdvisorLaunch`・`LiveChat`・`WeeklyReport`・`MeetingChat`） | 会議の記録を前提にした段で、文字起こしではない |

## 捨てた案

- 文字起こしの段を `TranscriptClient`（interface）と Live に分け、HQ の画面からも依存の口で使う: 今は HQ の画面に使い手が無い。使う画面ができたときに足す
- 録音と認識（①・②）を 1 つの target（`SpeechCapture` など）にまとめる: ① と録音は会議の事情を持ち、まとめると HQ が使うときに相手の音の取り込みまで入る
- `MeetingDomain` から `@_exported import TranscriptDomain` で見せ続ける: import を足す手間は減るが、どのファイルが文字起こしを使うかが宣言から読めなくなり、`make lint` の import と宣言の照合が効かなくなる
