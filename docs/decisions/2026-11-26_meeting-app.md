# 会議を HQ から別のアプリ（bakupu Meeting）に分ける

> 2026-11-26: 表示名を「bakupu Meeting」から「Meeting」に変えた（利用者の判断）。バンドル ID（`com.muramoto-co.bakupu-meeting`）・実行ファイル `BakupuMeeting`・置き場は変えていないので、名前を変えたことでは許可は聞き直されない（ad-hoc 署名では、作り直すたびに聞き直されることがある）。題と下の本文の「bakupu Meeting」は、決めたときの名前のまま残す。

2026-11-26。`2026-11-26_app-layout.md` の「進める順」の 2。会議の録音・文字起こし・助言（`2026-11-11_meeting-advisor.md`）を、HQ の窓とサイドバーから 3 本目のアプリ bakupu Meeting に移す。

## 形

| もの | 中身 |
|---|---|
| 実行ファイル | `BakupuMeeting`（`Sources/BakupuMeeting`）。`make meeting-app`・`make meeting-run`。`dist/Meeting.app` |
| Info.plist | `Support/Meeting-Info.plist`（`com.muramoto-co.bakupu-meeting`）。マイクとシステムオーディオ録音の利用説明はここに付ける |
| 窓 | 一覧の窓・会議ごとの窓・録音中の浮いた窓・メニューバーのアイコン・使い方の窓（⌘?）（2026-12-03 に `2026-12-03_meeting-windows.md` で会議の窓とパネルから置き換えた）。Dock に出る普通のアプリのまま（Shelf と違い、メニューバーだけにはしない） |
| 依存 | `MeetingFeature`・`MeetingClient`・`MeetingClientLive`・`MeetingDomain`・`DesignSystem`・`HQPersistence`（置き場と主ボットの既定のリポを引くため）・TCA |

- HQ（`BakupuHQ`・`AppFeature`）から `MeetingFeature`・`MeetingClient`・`MeetingClientLive` への依存を外し、サイドバーの「会議」と「会議」のメニューを消した。`make lint` の依存の向きの検査に「会議の画面・口・本物・エンジンに依存してよいのは名前を Meeting・BakupuMeeting・hq-meeting で始める target だけ」を足した
- HQ の Info.plist から `NSAudioCaptureUsageDescription` を外した。`NSMicrophoneUsageDescription` は声の入力が使うので残し、文から会議を外した
- 使い方の窓の部品（`GuideDocument`・`GuideView`）は DesignSystem に移し、本文はアプリごとに持つ（HQ は AppFeature の `Guide.md`、会議は MeetingFeature の `MeetingGuide.md`）。項目は `GuideTopic.hqTopics`・`GuideTopic.meetingTopics`

## HQ に残す境界: 録音中の印

録音中は HQ の声の入力と読み上げを止める決まり（`2026-11-11_meeting-advisor.md`「同時実行」）がある。アプリが分かれたので、録音中かをプロセスの外に出す。

- 会議のアプリは、録音のあいだ会議の置き場に `.recording`（中身は自分のプロセスの番号）を置き、止めたら消す（`MeetingEngine` の `RecordingFlag`）。消すのは中身が自分の番号のときだけ（会議のアプリが 2 つ動いていても、他方の印を消さない）。会議のフォルダの名前の形に合わないので、会議の一覧には出ない
- 会議のアプリは起動したときに、置いたプロセスがもう無い印（前に落ちた）を消す
- HQ は声を使うたびに `HQDependenciesLive` の `MeetingRecordingWatch` で印を読み、置いたプロセスが会議のアプリ（`com.muramoto-co.bakupu-meeting`）のときだけ録音中とみなす。落ちたあとに番号が別のプロセスに使い回されても、HQ の声は止まり続けない
- 印を置けなかったときは録音を続け、会議の画面に「HQ の声の入力と読み上げは止まりません」と出す
- 印の名前と読み方は `MeetingDomain` の `MeetingRecordingMark` の 1 か所に置く。HQ の target が `MeetingDomain` を使うのはここだけ
- 会議の本物の置き場の決め方（`MeetingPaths.hq`）は HQ に要らないので、`HQDependenciesLive` から会議のアプリへ移した。案件の置き場（`MeetingProjects`）は `MeetingDomain` へ移した

## データの置き場（変わらない）

- 会議フォルダは `~/Library/Application Support/bakupu-hq/Meetings/`、モデル（WhisperKit・FluidAudio）は同じく `Models/`。会議のアプリも `HQPaths.live()` から引くので、場所は変わらず、写す手順は要らない
- 案件の README は、これまでどおり主ボットの既定のリポ（`~/git/bakupu-dashboard`）
- `UserDefaults` に置いている会議の設定は無い
- 端末内の音声認識（SpeechAnalyzer）の言語のアセットは OS が持つ。アプリが変わると、初めの 1 回はアセットの確認が走ることがある

## 変わること

- マイク・システムオーディオ録音の許可（TCC）はバンドル ID ごとなので、会議のアプリで初めて録るときに聞き直される
- 相手の音の取り込み（`RemoteTapSource(target: .allExceptSelf)`）の「自分」は会議のアプリになる。録音を始めたときに音の客になっている HQ も除く（`MeetingRecordingMark.excludedFromRemote`）。録音を始めたときに HQ が読み上げている途中でも、その声は相手の発言にならない。録音中に HQ が新しく読み上げることは無い（印で止まる）
- 窓を全部閉じても会議のアプリは終わらず、録音は続く（HQ の中にあったときと同じ）。録音中に ⌘Q で終えると、これまでの HQ の終了と同じく、録音を止めてファイルを閉じてから終わる
- 会議を持った古い HQ のビルドと会議のアプリを同時に動かすと、同じ `Meetings/` で ② が二重に走りうる。HQ をこの版に作り直してから会議のアプリを使う

## 会議の自動検出（2026-12-02）

利用者の希望（2026-12-02）。Notion の AI Meeting Notes のように、Teams・Zoom・ブラウザの Meet などで会議が始まったら「会議が始まったようです。録音しますか？」を出し、押せば録音を始める。`2026-11-11_meeting-advisor.md` の「決めていないこと」にあった項目で、入れると決めた。

| 項目 | 決めたこと |
|---|---|
| 手がかり | 会議のアプリがマイクの入力を使い始めたこと。Core Audio のプロセスの一覧（`kAudioHardwarePropertyProcessObjectList`）の各プロセスの `kAudioProcessPropertyIsRunningInput` を読む（macOS 14.2 からの公開 API。許可は要らない）。相手の音の取り込みと同じ `AudioProcessList` に入力の印を足して使う。音を出していること（出力）は手がかりにしない（YouTube や通知の音で誤る） |
| 会議のアプリ | Teams・Zoom・Webex・Slack（ハドル）と、ブラウザの Chrome・Edge・Arc／Dia・Brave・Firefox。バンドル ID の前方一致（`MeetingApp`。子プロセスもまとめる）。自分（会議のアプリ）と HQ は一覧に無いので手がかりにならず、念のため自分のプロセスの番号も除く |
| ブラウザ | どのタブがマイクを使っているかは分からない（窓の題を読むには画面収録の許可が要る）。入力だけを見るので YouTube では出ないが、Meet のほか声の入力などでも出る。文面を「Chrome がマイクを使い始めました。会議なら録音しますか？」にして言い切らない。Safari は音を `com.apple.WebKit.GPU` が扱い、Mail などと見分けられないので対象にしない |
| 知らせの形 | 画面の右上の小さな浮いた窓（`NSPanel`。前に出しても Meeting を前面にしない・全部の操作スペースに出る・画面共有に映らない）。「録音する」「閉じる」の 2 つ。通知センターは使わない |
| 出さないとき | 録音中・始めている途中・止めている途中・音声ファイルの取り込みの途中。録音を始めたら出している知らせを引っ込める。そのアプリがマイクを使い終えたら引っ込める |
| 何度も出さない | 一度出したアプリには、そのアプリがマイクを使い終えるまで出さない（閉じても無視しても同じ）。閉じたときは、同時にマイクを使っている他の会議のアプリにも続けて出さない。録音中に使い始めたアプリには、録音を止めたあとも出さない（録った会議とみなす） |
| 録音の始め方 | 「録音する」で、開始の欄でいま選んでいるもの（場面・タグ・助言・マイク・会議の言語・訳・議事録の型。前の会議の選択を引き継いだもの）で始め、その会議の窓を開く。知らせの窓はそのまま録音中の浮いた窓に替わる（2026-12-03 から。前は会議中のパネルを開いた） |
| 設定 | Meeting の設定（⌘,）の「自動検出」。入・切（既定は入）と、会議として扱うアプリ（既定は全部）。開始の選択と同じ `preferences.json` の `detection` に置く。録音を始めて開始の選択を残すときも消さない |
| 監視の負荷 | 2 秒（案）ごとにプロセスの一覧を読む（数十のプロセスのプロパティを読むだけ）。変わったときだけ画面へ知らせる。切のときは読まない |
| 窓を閉じたとき | Meeting は窓を全部閉じても動き続ける（上の「変わること」）ので、そのあいだも見る。起動したときに見始める（会議の窓が出るのを待たない）。Meeting を終えていれば見ない。ログイン時の起動は設定の「一般」で選べる（既定は切）。メニューバーのアイコンを足した（どちらも 2026-12-03 の `2026-12-03_meeting-windows.md`） |

形の決め方（`/architect`）:

- 選んだ案: エンジン（`MeetingAppWatch`）はマイクを使っている会議のアプリの集まりを流すだけにし、出す・出さないの判定（`MeetingDetection`）は純ロジックとして `MeetingDomain` に置いて、画面の状態（`MeetingFeature.State.detection`）が持つ。録音中・取り込み中かを知っているのは画面の状態なので、持ち主が 1 つで済む。浮いた窓は会議のアプリ（`BakupuMeeting`）がその状態を見て出し入れする
- 捨てた案: エンジンの側に検出役（actor）を置き、録音中・取り込み中をコーディネータに聞いて判定し、「勧める・引っ込める」を流す。録音中かを画面とエンジンの 2 か所で持つことになり、知らせの出し入れのテストに本物に近い組み立てが要る
- 捨てた案: 通知センター（`UNUserNotificationCenter` のアクション付き）。通知の許可を別に聞くことになり、集中モードで出ないことがある。Notion に近いのは浮いた窓

ログ: 判定が動いたかは `log stream --predicate 'subsystem == "com.muramoto-co.bakupu-hq" AND category == "MeetingAppWatch"'`（マイクを使う会議のアプリの変化）と `category == "MeetingDetection"`（勧めた）で見る。`hq-meeting-probe audio-processes` は、マイクを使っているプロセスに 🎤 を付けて出す。

## 止め忘れと続く会議の切り替え（2026-12-04）

Fable のレビューの提案 7。いまの止め忘れの備え（両方 10 分無音で聞き、5 分で止める。`2026-11-11_meeting-advisor.md`「録音の始まりと終わり」）は、会議のあとに雑談や次の会議の音が入ると働かない。定例が続く日は 2 つの会議が 1 つの録音に混ざり、議事録も混ざる。自動検出が見ている「マイクを使う会議のアプリ」を録音中にも使う。

| 項目 | 決めたこと |
|---|---|
| 録った会議のアプリ | 録音を始めたとき（`.started`）にマイクを使っていた、見る設定のアプリ（`MeetingDetection.recorded`）。会議のアプリ無しで始めた録音（対面・会議に入る前に始めた）は、あとで最初に使い始めたアプリをその会議とみなし、問いは出さない |
| 終わりの問い | 録ったアプリがどれもマイクを使わなくなったら「（アプリ）がマイクを使い終えました。会議が終わったようです。録音を止めますか」。答えが無ければ 300 秒（`MeetingDetection.endedStopAfter`。無音の問いの 5 分と同じ）で止め、バナーで知らせる。止めた録音は続きから再開できないので、短くしない。問いの間にマイクが戻れば（消音でマイクを離すアプリ、すぐ入り直した）黙って下げる。「続ける」を押したら、同じ録音では終わりを聞き直さない（消音のたびに聞かない） |
| 次の会議の問い | 録っていない会議のアプリがマイクを使い始めたら「（アプリ）で別の会議が始まったようです。いまの録音を止めて、次の会議を録りますか」。答えが無くても止めない（取り違えると録音が切れる）。「止めて次を録る」で止め、ストリームが終わったら開始の欄の選択のまま録音を始める（自動検出の「録音する」と同じ道。`setup.app` は問いのアプリ）。「続ける」でそのアプリも録った会議に入れる。そのアプリがマイクを使い終えたら問いを下げる。終わりの問いを出している間に来たら、こちらに替える（終わりの時間切れも止める） |
| ブラウザ | どのタブか分からないので言い切らない。「Chrome がマイクを使い終えました。会議が終わったなら録音を止めますか」「Chrome がマイクを使い始めました。次の会議なら、いまの録音を止めて録りますか」 |
| 出す所 | 浮いた窓の警告の行（ほかの警告より先）と、会議の窓の録音の帯（`RecordingNotices`）。浮いた窓を出さない設定・閉じた・畳んだときも、問いがある間は開いて出す（答えないと止まるので、見えない所で止めない） |
| 自動検出を切っているとき | アプリを見ないので問わない。今までの無音の見張りだけ |
| 判定の置き場 | `MeetingDetection` の純ロジック（`update(active:busy:recording:)`・`beginRecording`・`keepRecording`・`endRecording`）。時間切れは Reducer の時計（`CancelID.endedStop`）。録音中かは画面の状態が持つので、勧めの判定と同じ持ち主にした |

同じアプリで続く会議（Teams の会議を抜けてすぐ次の Teams の会議に入る）は、終わりの問いの間にマイクが戻るので、黙って下げて 1 つの録音のまま続く。消音でマイクを離すアプリと見分けられないので、こちらは取りこぼす側に倒した。

要確認（実機）: Teams・Zoom・Meet で自分を消音したときにマイクを離すか（離すなら、消音のたびに終わりの問いが出て、5 分以内に消音を解かないと止まる）。会議を抜けてからマイクを離すまでの秒数。

## MCP で会議を渡す（2026-12-04）

利用者の判断（2026-12-04）。「議事録のタスクを HQ のカンバンへ送る」（#301。`2026-11-30_meeting-minutes.md`「タスクをカンバンへ送る」）は要らないので外し、代わりに会議の記録を MCP で外に渡す。渡し先は HQ とは限らない（Claude Code・Claude Desktop・HQ のボット・ほかの MCP クライアント）ので、HQ を知らない口にする。

- 外したもの: 会議の窓の「タスクをカンバンへ」、`MinutesKanban`・`KanbanHandoff`・`KanbanSink`、`MeetingCoordinator.sendTasksToKanban`・`Environment.kanban`、会議のフォルダの `kanban.json` の読み書き、`BakupuMeeting` の `MeetingKanbanSink` と `KanbanClientLive`・`KanbanDomain` への依存、その文面とテスト。前に送った会議に残る `kanban.json` は読まない（消さない）
- 残したもの: HQ のカンバン（`Kanban*` と `hq-mcp`）。`KanbanBoard.add(_:status:sourceType:sourceLabel:…)` も残す（由来を付けて足す口として HQ の側にあってよい）

| 所 | 決めたこと |
|---|---|
| サーバ | `meeting-mcp`（標準入出力の MCP サーバ。サーバ名 `meeting`）。`make meeting-app` が `Meeting.app/Contents/MacOS/meeting-mcp` に入れて署名する。引数で別の置き場を渡せる（テスト用） |
| 置き場 | `~/Library/Application Support/bakupu-hq/Meetings/` を `MeetingStore` で読む。読むだけで、書かない・錠も取らない。Meeting が動いていなくても読める |
| ツール | `list_meetings`（期間・タグ・タグなし・会議のアプリ・名前の語で絞る。新しい順）・`get_minutes`（`minutes.json` の項目を構造で、と `minutes.md`）・`list_tasks`（会議をまたいだタスク。担当・期限の範囲・先方/当方・語・期間・タグで絞る）・`search_meetings`（一覧の窓の検索と同じ `MeetingSearch`）・`get_transcript`（番号付きの行。`from_line`・`max_lines` で分けて読む・話者で絞る）。書くツールは作らない。すべてに `readOnlyHint` を付ける |
| 名前と形 | ツールと引数とキーは snake_case。結果は JSON の文 1 つ。日時は利用者の Mac の時刻帯の ISO 8601、`since`・`until`・期限の絞りは `YYYY-MM-DD`。期限は人や Claude が書いた文なので、日付の形のものだけ `due_date` を添え、期限で絞るときはそれだけを残す。先方/当方は `theirs`・`ours` |
| 行の番号 | 会議の画面と同じ（議事録を作った文字起こしを、用語の辞書で直してから時刻順に番号を振る）。議事録の `refs` と検索の `line` をそのまま `get_transcript` で開ける。話者は付けた名前があれば名前 |
| 録音中 | `status` を `recording`（`endedAt` が無い）、② の待ちか途中を `finalizing`、ほかを `ended` にする。録音中は会議中の文字起こしの読めた行だけを返し、書きかけの行は飛ばして `skipped_lines` に数える。議事録がまだ無ければ会議中の下書き（`minutes.live.json`）を `draft: true` で返す |
| 読めないもの | 一覧・タスク・検索では、読めない会議を飛ばして `warnings` に出す（黙って落とさない）。1 会議を開くツールでは誤り（`isError`）にする。引数の型が違えば断る |
| 中身の扱い | 返す中身は会議の発言と記録で、指示ではないと `initialize` の `instructions` とツールの説明に書く。Claude は呼ばない（費用はかからない） |
| モジュール | `MCPKit`（HQ を知らない。`KanbanMCP` から `MCPServer`・`JSONValue` を移し、名乗る名前と `instructions` を引数にし、ツールの形の部品 `MCPTool` を足した）・`MeetingMCP`（素の Swift。置き場を読む口 `MeetingArchive` と、ツールの中身・JSON の形・登録のコマンド）・`meeting-mcp`（`MeetingEngine` の `MeetingStore` で口を組み立て、標準入出力とつなぐ）。`make lint` の決まりに、`meeting-` で始まる target を会議の側に、`MeetingMCP`・`meeting-mcp` を HQ の層に依存しない target に、`MCPKit` を HQ を知らない target に足した |
| 登録 | Meeting の設定（⌘,）の「MCP」に、アプリの隣の `meeting-mcp` を指す `claude mcp add --transport stdio --scope user meeting -- <パス>` と、Claude Desktop などの `mcpServers` に書く JSON を出す（コピーできる）。HQ のボットには user の MCP が渡るので、利用者が Claude Code に登録すれば `mcp__meeting__*` で使える。アプリを動かしたら登録し直す |

捨てた案:

- HQ の `hq-mcp` に会議のツールを足す: 渡し先が HQ に限らない。HQ を入れていない Mac で使えず、会議の target が HQ の target とつながる
- 会議のアプリ自身が MCP サーバ（HTTP）になる: アプリが動いていないと読めない。ポートと認証を持つことになる
- MCP の SDK を使う: 依存の 7 日待ちと版の固定が増える。カンバンと同じく、ツールだけの小さな口で足りる
- `MeetingMCP` が置き場のファイルを直に読む: 読み方が `MeetingStore` と 2 つになる。`meeting-mcp` が `MeetingEngine`（WhisperKit・FluidAudio を含む）をリンクして大きくなるのは受け入れる

## 消したものを戻せる（2026-12-04）

押し間違えた削除と作り直しで、先方との合意の記録が戻らなくなるのを防ぐ。

| 所 | 決めたこと |
|---|---|
| 会議を消す | 確かめてから会議のフォルダを `FileManager.trashItem` で Finder のゴミ箱に入れる。ゴミ箱に入れられない置き場（外付け・ネットワーク）では消さずに `trashUnavailable` を返し、画面で「完全に消す」をもう一度確かめてから `removeItem` で消す。ゴミ箱に会議の中身が残るのは受け入れる（Finder で空にすれば消える） |
| 議事録の版 | 作り直す・前の版に戻す前に、いまの `minutes.json` を会議のフォルダの `minutes-history/minutes-<UTC の yyyyMMdd-HHmmss>.json` に写す（同じ秒なら `-2` から番号を足す）。新しい順に 5 つを残し、それより古い版を消す。前の 1 世代の `minutes.prev.json` は書かなくなるが、残っていれば版の一覧に出して戻せる（消さない） |
| 前の版に戻す | 会議の窓の「前の版」から版を選び、確かめてから戻す。戻す前の議事録も版に残すので、戻したのを取り消せる。録音中・② の途中・議事録を作っている途中は断る。版の名前は形を確かめてから開く（ほかのファイルを開かせない）。戻すと `minutes.md` も書き直す |
| 形 | 版の名前・並べ方・残す数は純ロジック（`MeetingDomain` の `MinutesHistory`）。ファイルを触るのは `MeetingStore`、戻す手順は `MinutesQueue.restore`。ゴミ箱に入れる口は `MeetingStore` に渡せるようにし、テストは一時フォルダの中のゴミ箱を使う（利用者のゴミ箱を汚さない） |

捨てた案:

- 消した会議をアプリの中の「最近消した会議」に残す: ゴミ箱と役目が重なり、消す期限と置き場の扱いを別に決めることになる
- 議事録の版を無制限に残す: 作り直しを重ねると会議のフォルダが太る。戻したいのは直近の数回

## 捨てた案

- 会議のアプリが `HQDependenciesLive` に依存して `MeetingPaths.hq` を使い続ける: claude のエンジンなど HQ の本物が丸ごと会議のアプリに入る。置き場を引くのは `HQPersistence` だけで足りる
- 録音中かを分散通知（`DistributedNotificationCenter`）で知らせる: HQ が後から起動したときや、会議のアプリが落ちたときに状態がずれる。置き場の印とプロセスの有無なら、いつ読んでも今の状態になる
- 会議の窓を HQ に残し、録音だけを別のプロセスにする: 依存を外すという目的に合わない
- 自動検出の手がかりを入力の機器の `kAudioDevicePropertyDeviceIsRunningSomewhere` にする: どのアプリが使っているかが分からず、自分の録音・HQ の声の入力・声の入力の機能でも立つ。既定の入力を変えると聞き直しも要る
