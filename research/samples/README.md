# 検証用サンプル

実機がないので、公開されている RAF と撮って出し JPEG のペアで検証する。

- DPReview のサンプルギャラリー（X100VI, X-T5 など）には RAF と JPEG が同じショットで揃っている
- ファイル名を揃えて置く: `DSCF0001.RAF` と `DSCF0001.JPG`
- JPEG 側のフィルムシミュレーションは EXIF の MakerNote に入っている。exiftool で確認:
  `exiftool -FilmMode -Saturation -HighlightTone -ShadowTone -WhiteBalanceFineTune DSCF0001.JPG`
- Provia で撮られたペアを最初に集める。Classic Chrome はその次

このディレクトリの中身は git 管理外。

## Leica の DNG と JPEG（Leica Standard の LUT）

- DPReview のサンプルギャラリー（Leica Q3、M11 など）に DNG と JPEG が揃っている
- JPEG の仕上がり設定が Standard のものだけを使う。`exiftool -a -G1 -s L1000123.JPG | grep -i -e film -e style -e saturation -e contrast` で確認する（タグ名は機種で違う）
- `samples/leica/` に `L1000123.DNG` と `L1000123.JPG` のように同じ名前で置く
- `uv run python scripts/fit_look.py samples/leica/*.DNG --title "Leica Standard" --out luts/fitted/Leica_Standard.cube`
- 場面が偏ると、写っていない色は近くの補正を延ばしただけになる。肌、空、緑、赤い物、夜の光源など、色の違う場面を 10 組以上集めたい

## iPhone の DNG（露出アンカー、#6）

- FilmSim で撮った DNG を写真アプリから AirDrop で Mac に送り、`samples/iphone/` に置く
- `uv run python scripts/iphone_anchor.py samples/iphone/*.DNG --ev 0 -0.35 --libraw` で、中央の明るさ、無地の面から出したアンカー、白飛びまでの段数を出し、`out/iphone_anchor/sheet.jpg` に候補の EV ごとの現像を並べる
- 線形化は CIRAWFilter（`scripts/ci_linear.swift`）なので macOS でしか動かない。LibRaw は iPhone の DNG の周辺減光の補正を掛けないので、周辺の明るさは比べられない
- アンカーの値を直接出せるのは、画面いっぱいの無地の面（白い壁など）だけ。明暗差のある場面は、並べた現像を見て判断する

## iPhone のプレビューのコマと DNG（#65）

- Debug ビルドの Settings → 開発用で「DNG も写真ライブラリに保存」と「プレビューのコマも保存（PNG）」をオンにして撮る
- 写真アプリから AirDrop で送る（共有の「オプション」で「すべての写真データ」をオン）。`FilmSim 日時.DNG` と `FilmSim 日時 preview.PNG` が対になる
- `samples/iphone-2026-12-01-ev/` のようにフォルダにまとめて、`uv run python scripts/preview_vs_photo.py samples/iphone-2026-12-01-ev/` で、写真がプレビューより何段明るいかを出す

## 白い紙・グレーカードとホワイトバランス（#71）

- Debug ビルドの Settings → 開発用で「DNG も写真ライブラリに保存」をオンにし、要るなら「プレビューのコマも保存（PNG）」と「iPhone の写真も保存（HEIC）」もオンにする
- 白い紙かグレーカードを画面の真ん中に置き、ピントを合わせて撮る。光が均一に当たり、白飛びしない明るさにする。`FilmSim 日時.DNG` に `FilmSim 日時 preview.PNG` と `FilmSim 日時 iphone.HEIC` が対になる
- `uv run python scripts/neutral_card.py --sheet samples/<フォルダ>/` で、紙の R/G と B/G（log2、0 が中立）を、as-shot の写真、プレビュー、iPhone の写真のそれぞれで出し、as-shot の写真の紙を中立にするレシピの WB R / WB B も出す
- 紙は 35mm 相当に切った画面の真ん中の 1/10 角で測る。紙が別の場所にあるときは `--box 左,上,右,下`（切った画面に対する割合）で指定する。`--sheet` で `out/neutral_card/` に測った枠を描いた画像を出すので、紙が枠を埋めているかを確かめる
