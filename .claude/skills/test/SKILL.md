---
name: test
description: 変更した場所に応じて、コア (swift test) とアプリ (scripts/app_tests.sh) のテストを実行して結果を報告する。コードを変更したあとの確認と、dev に push する前に使う。
---

変更した範囲のテストを実行して結果を報告せよ。`dev` では CI が走らないので、ここでの確認が唯一の網になる。

引数: $ARGUMENTS （`core`、`app`、`all`。なければ両リポジトリの `git status` と `origin/dev..HEAD` から選ぶ）

| 変更した場所 | 実行するもの |
|---|---|
| コアの `Sources/`、`Tests/` | `swift test --package-path ../Bubilator88Core`。`Sources/` なら `/regression` も |
| コアの公開 API、`#if DEBUG`、`@_spi` | 上に加えて `../Bubilator88Core/scripts/check-api.sh` と `swift test -c release --package-path ../Bubilator88Core -Xswiftc -enforce-exclusivity=checked` |
| `Bubilator88/`、`Bubilator88Tests/`、`Shared/`、`.xcodeproj` | `scripts/app_tests.sh` (ユニットテストと TSan。1〜3 分) |
| `scripts/*.py` | `python3 -m unittest discover -s scripts/tests` |
| `Package.resolved` (コアの更新) | `python3 scripts/test_pinned_core.py --configuration debug release --mode checked` |
| `windows/`、コアの `Sources/CApi/` | Mac では確かめられない。そう報告する。CI は `gh workflow run` で手動実行できるが、ユーザーに頼まれたときだけ |

- アプリのテストに `xcodebuild test` を直接使わない。実際のセーブデータと設定が書き換わる。
  `app_tests.sh` は退避して元に戻す。アプリが起動中なら止まるので、ユーザーに終了を頼む。
- 時間のかかるものは、互いに独立していれば並行して実行する。
- 失敗したら、テスト名と原因を分析して報告する。1 回だけの失敗も「たまたま」で済ませず、
  再実行の結果と合わせて伝える。成功したらテスト数を報告する。
