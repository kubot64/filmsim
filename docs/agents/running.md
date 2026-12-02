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
- `make device CONSOLE=1` は起動したまま、アプリの標準出力（`print`）を流す。動きを追うときは一時的に `print("DBG …")` を足し、バックグラウンドで流してから操作してもらい、`DBG` を grep する。commit する前に消す
- アプリが端末に保存したファイルは Mac に取り出せる。撮影の記録（寄せた明るさ、露出補正）は次のとおり：
  `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier com.morikubo.FilmSim --source "Library/Application Support/Shots.json" --destination <保存先>`
- 撮った DNG、プレビューのコマ（PNG）、iPhone の写真（HEIC）、アプリの写真（HEIC）は、Settings の開発用で「Mac に取り出せるよう端末にも残す」をオンにして撮ってもらえば、`scripts/pull_captures.sh [--clear] [フォルダ名]` でケーブル越しに `research/samples/` へ取り出せる（`--clear` は取り出したあと端末の分を空にする）。オンにする前に撮ったものは、写真アプリから AirDrop で送ってもらう。比べ方は `research/samples/README.md`
