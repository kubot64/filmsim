`scripts/fetch_luts.sh` がここに公式 LUT を置く。

- `FLog2_to_PROVIA_65grid_V.1.00.cube`
- `FLog2_to_CLASSIC-CHROME_65grid_V.1.00.cube`

- `Standard_65grid.cube`：色を足さないトーンカーブだけのルック。`research/scripts/bake_standard.py` で焼いたもの
- `Portra400VC_65grid.cube`：Kodak の技術資料から `research/scripts/bake_negative.py` で焼いたもの

自分で焼いた LUT は、公式 LUT と違い git で管理する。`.gitignore` が外すのは公式 LUT（`FLog2_to_*.cube`）だけなので、焼いた LUT を足すときに `.gitignore` は直さなくてよい。CI は、git で管理している `.cube` がすべて Release のアプリに入っていることを確かめる。

ファイル名は `FilmSimCore/Recipe.swift` の `lutFileName` と一致させること。
公式の .cube は git 管理外。XcodeGen がこのフォルダをアプリのリソースとして取り込む。
App Store に出す Release 構成では公式の .cube を外す（`docs/adr/0010-no-fujifilm-luts-in-app-store-build.md`）。
