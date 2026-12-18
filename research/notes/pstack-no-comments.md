# pstack の `/no-comments`

`/no-comments` は、レビュー前に別のエージェントへコメントの点検を任せ、採用した指摘を呼び出し元が修正する pstack のスキル。
2026-12-02 に Cursor 公式リポジトリの `main`（pstack 0.15.50）の定義を確認した。 [pstack ガイド](https://github.com/cursor/plugins/blob/main/pstack/docs/guide/05-build-and-clean.md#strip-the-comments-with-no-comments) [プラグイン定義](https://github.com/cursor/plugins/blob/main/pstack/.cursor-plugin/plugin.json)

## 呼び出し方と対象範囲

Cursor での公式例は `/no-comments the diff`。Claude Code では `/pstack:no-comments` と入力する。
対象のファイルや差分を指定できる。指定がなければベースブランチ（既定は `main`）からの差分を、作業ツリーの変更も含めて点検する。 [pstack ガイド](https://github.com/cursor/plugins/blob/main/pstack/docs/guide/05-build-and-clean.md#strip-the-comments-with-no-comments) [Claude Code アダプター](https://github.com/cursor/plugins/blob/main/pstack/docs/harness/claude-code.md#tools) [スキル定義](https://github.com/cursor/plugins/blob/main/pstack/skills/no-comments/SKILL.md#scope)

## コメントを残す基準

呼び出し元が **Comment Sicko** に対象を渡す。Comment Sicko は、コードを読み上げるコメント、区切り見出し、コメントアウトしたコード、回避策の長い説明を削除対象にする。
公式ガイドはレビューを「read-only」と呼ぶ。エージェント定義で許される編集範囲はコメントに限られ、呼び出し元がレビュー後にアプリケーションコードの修正を担う。 [pstack ガイド](https://github.com/cursor/plugins/blob/main/pstack/docs/guide/05-build-and-clean.md#strip-the-comments-with-no-comments) [Comment Sicko の定義](https://github.com/cursor/plugins/blob/main/pstack/agents/comment-sicko.md) [スキル定義](https://github.com/cursor/plugins/blob/main/pstack/skills/no-comments/SKILL.md#steps)

Comment Sicko が残すのは、法務やライセンスのヘッダー、変更できない外部依存やプロトコルが強いる自明でない挙動、公開 API の契約を定義する doc コメント、コードで表せない制約を説明する issue や RFC へのリンク、`// prettier-ignore` や書式上の規則などに限った lint 抑制。
正しさや安全性に関わる lint や型チェックの抑制は削除対象で、その原因を示すシンボルを `MUST KILL` として報告する。自分たちのコードの意外な挙動を説明するコメントも削除対象になり、名前や型、構造の見直しを同じ印で報告する。 [Comment Sicko の定義](https://github.com/cursor/plugins/blob/main/pstack/agents/comment-sicko.md)

## 指摘後のコード変更

呼び出し元はレビュー結果と差分を確認し、採用した指摘の原因を対象範囲内で修正する。
「消すな」などのコメントが主張する制約は、周辺コードや呼び出し先を調べて確かめる。型、実行時チェック、テスト、CI の lint で制約を表す案を提示し、承認を得たら実装してコメントを削除する。承認がなければ、残す基準に該当しないコメントを削除し、強制できていない制約を報告する。 [スキル定義](https://github.com/cursor/plugins/blob/main/pstack/skills/no-comments/SKILL.md#steps)

Comment Sicko を起動できない場合の手順は、確認したスキル定義では未規定。呼び出し元が同じ基準で点検する代替手順は、調査時点で未マージの提案にある。 [スキル定義](https://github.com/cursor/plugins/blob/main/pstack/skills/no-comments/SKILL.md#steps) [issue #1319](https://github.com/cursor/plugins/issues/1319) [PR #1334](https://github.com/cursor/plugins/pull/1334)

## filmsim で使う場合

filmsim の規約は、Swift のファイル先頭にある Python の写し元、定数の出典、性質のテストの `INV-…` をコメントに書くよう求めている。適用時はこれらを残す条件に含める。 [コードの書き方](../../docs/agents/coding.md)
