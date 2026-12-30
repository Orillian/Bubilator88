---
name: build
description: アプリ全体を、手元のコアと組み合わせてビルドし、エラーを報告する。Swift コード変更後の全体ビルド確認に使う。
---

アプリ全体をビルドしてエラーを報告せよ。

```bash
mkdir -p build
xcodebuild -workspace Bubilator88Dev.xcworkspace -scheme Bubilator88 \
  -configuration Debug -destination 'platform=macOS' build > build/xcodebuild.log 2>&1
echo "exit $?"; grep -E "error:|BUILD (SUCCEEDED|FAILED)" build/xcodebuild.log | sort -u
```

- `Bubilator88Dev.xcworkspace` を使う。`Bubilator88.xcodeproj` でビルドすると、
  `../Bubilator88Core` の変更ではなく `Package.resolved` が固定しているコアが入る。
- 固定しているコアで通ることを確かめたいとき (コアの更新後など) は、`-workspace …` を
  `-project Bubilator88.xcodeproj` に替える。
- 成否は終了コードと `BUILD SUCCEEDED` で判断する。失敗したらエラーを分析して修正を提案する。
