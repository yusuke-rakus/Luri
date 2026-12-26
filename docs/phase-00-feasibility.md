# Phase 0　技術検証と採用判断

| 実装状況 | 検証状況 | 確認日 | 次の実装 |
| --- | --- | --- | --- |
| 対象外（調査のみ） | 一部検証済み | 2026-12-25 | [Phase 1](phase-01-viewer.md) |

**調査の目的**　個人の Mac で写真現像を完結でき、後から Codex を追加できる構成を選ぶ。未検証項目は下表の Phase で確かめる。

## 技術選定

| 領域 | 採用案 | 比較と判断 |
| --- | --- | --- |
| UI | Swift 6 系・SwiftUI・AppKit | SwiftUI を画面の基本にし、精密な入力と描画には AppKit を併用する。Tauri は他 OS への展開に強いが、WebView とネイティブ描画の統合が増える |
| 画像処理 | Core Image・MetalKit | 標準フィルターと色管理を使い、画質が不足する処理だけ Metal で補う。全面的な独自実装は初期の検証範囲が広い |
| RAW | CIRAWFilter | Apple 標準で対象機種を先に確認する。未対応機種には LibRaw を検討するが、デコード後の色や階調を別途設計する必要がある |
| 編集状態 | Observation・Swift Concurrency | UI の状態更新と重い画像処理を分け、写真 ID と編集番号で古い結果を除外する |
| 保存 | Codable・写真別 JSON | 個人利用で設定の復元を優先する。大量の写真を横断検索する要件が出たら SQLite 等を再評価する |
| AI | Codex App Server | Swift から標準入出力で接続でき、追加の言語ランタイムを省ける。実験的な隔離機能の互換性が課題 |

参考資料　[Tauri のプロセス構成](https://v2.tauri.app/concept/process-model/)・[Apple CIContext](https://developer.apple.com/documentation/coreimage/cicontext)・[LibRaw の対象範囲](https://www.libraw.org/about)

## 対象カメラ

第一候補は **Sony α6500（ILCE-6500）**。使用機種は暫定で、最初の実写ファイルの機種情報で確認する。[ソニーの仕様](https://www.sony.jp/ichigan/products/ILCE-6500/spec.html)では RAW は ARW 2.3、3:2 の L サイズは 6000 × 4000。JPEG でも記録できる。[Apple の macOS 27 対応表](https://support.apple.com/ja-jp/127493)には Sony Alpha 6500 が掲載されている。手元の RAW のデコードと画質は未検証。

## Codex 単体の確認記録

macOS 27.3、Apple Silicon、ChatGPT ログイン済みの環境で実施。Homebrew 版は [0.180.0](https://github.com/openai/codex/releases/tag/rust-v0.180.0)、ChatGPT 同梱版は 0.180.0-alpha.5.1。検証には Homebrew 版と macOS 付属の赤い球のアイコンを使用した。個人の写真は送信していない。

| 項目 | 結果 |
| --- | --- |
| CLI 直接実行 | PNG を入力し、JSON Schema で指定した色と露出値を JSONL の完了イベントから取得 |
| App Server | 標準入出力で接続。実験的な隔離設定の有効化、空のツール一覧と実行環境、画像データの直接入力を確認 |
| 1 回目 | 色を赤と判定し、指示した露出 +0.35 EV を返した。ターン所要時間 2.37 秒 |
| 2 回目 | 画像と前回値を再送せず「0.10 EV 下げる」と指示。赤を維持して +0.25 EV を返した。3.05 秒 |
| 通信 | 応答のテキスト差分、ターン完了、利用制限情報の取得に成功 |
| 読み取り範囲 | 最小システム領域と作業先の許可だけでは、一時領域の親フォルダに置いた検証用 JSON も読めた。一時領域を明示的に拒否し、必要なパスだけ再許可すると範囲外の JSON は読み取りを拒否された |

モデルは検証時に選択された gpt-6.3-astra。露出値はテスト指示で指定した。実写真に適した値を自律的に選べるか、実用解像度で何秒かかるかは未確認。上記のアクセス試験はサンドボックス内のコマンドが対象で、CLI プロセス全体の隔離を保証しない。

## 残る検証

| 担当 | 確かめること |
| --- | --- |
| [Phase 1](phase-01-viewer.md) | 実写 RAW の互換性、向きと色、プレビュー速度 |
| [Phase 2](phase-02-develop.md) | 階調、ホワイトバランス、連続操作中の描画 |
| [Phase 3](phase-03-persistence-export.md) | 色の一致、再起動後の再現、原本保護 |
| [Phase 4](phase-04-assistant.md) | 実写真の判断、キャンセル、CLI 全体のアクセス制限、非対応時の停止 |
| [Phase 5](phase-05-quality.md) | 実機での総合評価と回帰確認 |

[設計書一覧](README.md) · [次へ　Phase 1](phase-01-viewer.md)
