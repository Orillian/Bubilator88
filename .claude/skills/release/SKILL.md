---
name: release
description: コアとアプリの dev を main に入れ、タグを打ってリリースを公開する。ユーザーが /release と入力したときだけ使う。
disable-model-invocation: true
---

`dev` にたまった変更をリリースせよ。

引数: $ARGUMENTS （対象とバージョン。例: `1.9.0`、`win 1.5.0`、`1.9.0 と win 1.5.0`。なければ 0 で提案する）

**ユーザーの確認が必要な箇所は 3 つ: 対象とバージョン (0)、コアのタグ (1)、公開 (4)。**
どれも取り消しにくい。前の確認を次の確認の代わりにしない。

## 0. 準備

1. 両リポジトリで `git fetch --tags`。`dev` にいて、`origin/dev` と一致し、`origin/main` を
   含むことを確かめる。コアの `Package.resolved` に Libraries.dev だけが増える差分は無害。
2. 変更を集める。
   - アプリ: 前回のタグ (macOS は `v*`、Windows は `win-v*`) から `dev` まで
   - コア: アプリの `Package.resolved` の revision から `origin/dev` まで
3. 開いている issue のうち、今回の変更で対応したものを探す。PR やコミットが issue 番号に
   触れていないことがあるので、内容で突き合わせる。
4. 対象 (macOS / Windows / 両方)、アプリとコアのバージョン、主な変更点を示して確認を取る。
   コアは修正だけならパッチ、API の追加があればマイナー。

## 1. コア (固定中の revision より後に変更があるときだけ)

1. `/test` のコアの項目と `/regression` を通す。
2. `dev` → `main` の PR を作る (英語)。CI が全件成功したらマージする (下の「マージ」)。
3. **確認を取ってから**タグを打つ。タグは 1 回のリリースに 1 つ。手元で `git tag` は使わない。

   ```bash
   gh workflow run release-tag.yml -R bubio/Bubilator88Core --ref main -f version=X.Y.Z
   ```

## 2. アプリの `dev`

1. コアを更新したとき:
   - `project.pbxproj` の `minimumVersion` を上げ、
     `xcodebuild -resolvePackageDependencies -project Bubilator88.xcodeproj -scheme Bubilator88`
     を実行し、`Package.resolved` が新しい版を指すことを確かめる
   - `git -C ../Bubilator88Core fetch --tags` のあと `python3 scripts/make_blank_disk_templates.py`。
     変わるのは manifest の 2 行だけのはず
2. `docs/develop` の参照を更新する。dev-docs の push が先。
3. バージョンを上げる。
   - macOS: `project.pbxproj` のすべての `MARKETING_VERSION` と、`CURRENT_PROJECT_VERSION` (+1)
   - Windows: `windows/Bubilator88.Windows/` の `Bubilator88.Windows.csproj` と `app.manifest`
4. README、ヘルプ (日英)、`web/` に、今回の変更で古くなった記述がないか確かめる。
5. `/build` と `/test` を通し、コミットして push する。
6. 署名、entitlements、`Info.plist` の書類の宣言、Quick Look 拡張、`release.yml` のどれかが
   変わったときは、`gh workflow run release.yml --ref dev` で DMG を作り、AGENTS.md の
   "Checking What a First-Time User Gets" に従って VM で確かめる。

## 3. `dev` → `main`

PR を作り (タイトルは英語、本文は日本語)、CI が全件成功したらマージする。`web/` はここで公開される。

## 4. 公開

1. リリースノートを英語で書く。前回の `gh release view <tag>` の構成に合わせる。既定の動作が
   変わるもの、セーブステートの互換性は必ず書く。
2. 全文を見せて**確認を取ってから**、`main` のマージコミットを対象に公開する。
   公開すると配布が始まり、アプリの更新通知と Homebrew にも反映される。

   ```bash
   gh release create win-vA.B.C --target <SHA> --title win-vA.B.C --notes-file <file> --latest=false
   gh release create vX.Y.Z --target <SHA> --title vX.Y.Z --notes-file <file> --latest
   ```

## 5. 公開後

1. ワークフローが成功し、配布物 (DMG / zip とインストーラー) がリリースに付いたことを確かめる。
   macOS は `update-tap` ジョブも見る。失敗してもリリースは成功に見える。
2. 対応した issue へのコメント案を示し、確認を取ってからコメントして閉じる。
   要望どおりでない点は、どう違うかを書く。
3. 結果と、残っていることを報告する。

## マージ

- `gh pr checks N --json name,bucket` で全件 `pass` を見てから、別のコマンドでマージする。
  `gh pr checks` は失敗でも終了コード 0 を返すことがある。
- `gh pr merge N --merge --match-head-commit <SHA>`。**`dev` は削除しない。**
- "not acquired by Runner" での中止はマシン不足。`gh run rerun <run> --failed` でやり直す。
- マージしたら `dev` を `main` にそろえる:
  `git fetch && git merge --ff-only origin/main && git push origin dev`
