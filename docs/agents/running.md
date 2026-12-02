# アプリを動かして確かめる

シミュレータと実機（iPhone）でアプリを動かすときの手順と、はまりどころ。

## worktree で動かす

- メインのチェックアウトが別のセッションのブランチにあるときは、自分の worktree を `git worktree add .claude/worktrees/<名前> -b <ブランチ> origin/main` で切り、そこで `scripts/worktree_setup.sh` を走らせてから作業する。`.claude/worktrees/` は git 管理外で、アプリのファイル欄でも開ける
- セッションの worktree では、SessionStart のフック（`scripts/worktree_setup.sh`）が、元のチェックアウトにある git 管理外のものを用意する。素材（`research/samples/` の中身）、`.device.env`、`.claude/settings.local.json` はリンクし、公式 LUT はコピーする。測定、`make device`、テストは元のチェックアウトと同じように動く
- 新しい素材のフォルダは、元のチェックアウトの `research/samples/` に置く。worktree の中に作ると、リンクではないので worktree と一緒に消える

## シミュレータ

- 操作とインストールは iOS Simulator の道具（`mcp__Claude_Code_iOS_Simulator__control`）で、端末を指定せずに行う。指定しなければ、ほかのセッションが使っていない端末を選ぶ。結果に「ほかのセッションが使っていた」と出たら別の端末に替える。端末を指定したり `xcrun simctl install` で直接入れたりすると、ほかのセッションが同じ端末に別のビルドを入れて、見比べたいものが入れ替わる
- カメラがないので、プレビューには合成した場面（`SimulatorScene`）が出る。シャッターと露出補正のボタンは押せない（`isReady` が false）
- 起動してから数秒は LUT を読み込んでいて、ルックの掛かっていない映像が出る。色を見るのは読み込みを待ってから
- 画面が切り替わった直後のタップは、1 回目が効かないことが多い。効かなければもう一度タップする
- 設定の値（UserDefaults）は、起動引数で渡す。`xcrun simctl launch <udid> com.morikubo.FilmSim -<key> <value>`
  - 負の数は `-` で始まって別の引数と読まれるので、plist の形で渡す：`-captureExposureBias '<real>-2</real>'`
  - `simctl spawn … defaults write` も、アプリのフォルダの plist を `defaults write` で書き換えるのも、効かなかった（2026-12-01）
  - アプリが値を保存し直すので、試したあとは `-<key> 0` などで起動し直して戻す

## 実機（iPhone）

- `make device` で、Debug ビルド、インストール、起動までを 1 回で行う（`scripts/install_device.sh`）。チーム ID と端末の UDID は、リポジトリ直下の `.device.env`（commit しない）に書く
- 失敗したときは、スクリプトが人のすることを返す。iPhone が見えない（ロック解除、データを送れるケーブル、「このコンピュータを信頼」）、ロック中で起動できない（ロックを解除してアイコンをタップ）、開発元を信頼していない（設定 → 一般 → VPN とデバイス管理）
- 設定の値（UserDefaults）は、起動引数で渡せる。`--` のあとに書く（ないと devicectl が自分の引数と読んで失敗する）。その起動のあいだだけ効く。たとえば、端末にも残す設定で起動し直して撮ってもらうとき：
  `xcrun devicectl device process launch --device <udid> --terminate-existing com.morikubo.FilmSim -- -keepCapturesForMac YES -saveDNG YES -saveIPhonePhoto YES`
- `make device CONSOLE=1` は起動したまま、アプリの標準出力（`print`）を流す。動きを追うときは一時的に `print("DBG …")` を足し、バックグラウンドで流してから操作してもらい、`DBG` を grep する。commit する前に消す
- アプリが端末に保存したファイルは Mac に取り出せる。撮影の記録（寄せた明るさ、露出補正）は次のとおり：
  `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.morikubo.FilmSim --source "Library/Application Support/Shots.json" --destination <保存先>`
- 撮った DNG、プレビューのコマ（PNG）、iPhone の写真（HEIC）、アプリの写真（HEIC）は、Settings の開発用で「Mac に取り出せるよう端末にも残す」をオンにして撮ってもらえば、`scripts/pull_captures.sh [--clear] [フォルダ名]` でケーブル越しに `research/samples/` へ取り出せる（`--clear` は取り出したあと端末の分を空にする）。オンにする前に撮ったものは、写真アプリから AirDrop で送ってもらう。比べ方は `research/samples/README.md`

## 実機のスモークテスト（XCUITest）

カメラと写真ライブラリを通る撮影を、接続した iPhone で確かめる（#123、#45）。UI テストのターゲットは `ios/project.yml` の `FilmSimUITests`、同じ名前のスキームで回る。何を撮り、何を確かめるかは `DeviceSmokeTests` と `scripts/device_smoke.sh` の先頭のコメントにある。

- `make device-test` で、ビルド、インストール、テスト、Mac 側の確かめまでを 1 回で行う（`scripts/device_smoke.sh`）。チーム ID と UDID は `make device` と同じ `.device.env` から読む。通ると `OK: 2 shots added …` を出す
  - iPhone は縦に立てて動かさず、暗い所と明るい所の両方が前面にも背面にも映る向きに置く。露出の確かめは画面の明るさで見るので、一様な場面（伏せて置くなど）では skip になる
  - 別の露出補正で試すときは `make device-test THIRDS=-1`（⅓ 段の数で、-9 から 9）
  - テストを 1 つだけ回すときは `make device-test ONLY=testFrontCameraShot`。Mac 側の確かめは飛ばし、テストが `XCTAttachment` で付けたスクリーンショットなどを `ios/build/DeviceSmoke/<日時>-attachments/` に取り出す（通ったテストでは `lifetime = .keepAlways` のものだけ残る）。使い捨ての確かめは、`FilmSimUITests` にテストのクラスを一時的に足して `ONLY=<クラス>/<メソッド>` で回し、commit する前に消す
  - 撮った写真は、iPhone の写真と一緒に写真ライブラリと端末のフォルダ（`pull_captures.sh` で取り出せる）に入る。要らなければ写真アプリで消す
  - シミュレータではカメラがないので skip になる
- 実行中は iPhone のロックを解除したままにする。ロック中だと `xcodebuild` は 15 分ほど待ってから「Lost pending connection to the test runner before launch」で失敗するので、スクリプトは始める前にロックを確かめて止まる。テストの間（数分）は自動ロックを切っておくと確実
- 初回の準備
  - アプリと同じ開発元（Personal Team）でテストランナー（`FilmSimUITests-Runner`）も署名される。`make device` が通る端末なら、追加の設定は要らなかった（2026-12-02、iPhone 18 Pro Max、iOS 27.2）
  - カメラと写真の許可を聞かれたら、テストが「許可」を押す。すでに答えてあれば何も出ない
  - 初めてランナーを起動するときは、端末の準備で数分かかることがある
- 失敗したとき
  - 結果は `ios/build/DeviceSmoke/<日時>.xcresult` に残る。`open` で Xcode に開くと、どの手順で止まったかと、そのときの画面が見られる。端末なしで要点だけ見るなら `xcrun xcresulttool get test-results tests --path <xcresult>`
  - テストが失敗すると、`xcodebuild` は端末の診断情報を最大 10 分集めてから終わる。待たずに止めてよい
  - `Device check failed` は、テストは通ったが、記録が増えなかったか、値が違ったか、写真の形や向きが違ったということ。シャッターが撮影を始めなかったときもこちらで分かる
