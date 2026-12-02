`scripts/fetch_luts.sh` がここに公式 LUT を置く。

- `FLog2_to_PROVIA_65grid_V.1.00.cube`
- `FLog2_to_CLASSIC-CHROME_65grid_V.1.00.cube`

- `Standard_65grid.cube`：色を足さないトーンカーブだけのルック。`research/scripts/bake_standard.py` で焼いたもの
- `Portra400VC_65grid.cube`：Kodak の技術資料から `research/scripts/bake_negative.py` で焼いたもの

この 2 本は自分で焼いたものなので、公式 LUT と違い git で管理する（`.gitignore` の例外）。

ファイル名は `FilmSimCore/Recipe.swift` の `lutFileName` と一致させること。
公式の .cube は git 管理外。XcodeGen がこのフォルダをアプリのリソースとして取り込む。
App Store に出す Release 構成では公式の .cube を外す（`docs/adr/0010-no-fujifilm-luts-in-app-store-build.md`）。
