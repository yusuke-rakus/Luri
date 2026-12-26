# Phase 1　個人用 Mac へのインストールと更新

| 実装状況 | 所属 | 更新日 |
| --- | --- | --- |
| **実装済み** | [Phase 1 のアプリ基盤](phase-01-viewer.md) | 2026-12-26 |

**完了条件**　同じ Mac・同じユーザーで、内容の異なる新版をインストールしても、旧版の署名識別条件を満たす。更新に失敗した場合は旧版をそのまま使える。

## 更新しても変えないもの

macOS が更新前後のアプリを識別する条件（Designated Requirement、以下 DR）を、署名識別子と署名に使った証明書の組み合わせで固定する。ビルドごとに変わり得る実行コードのハッシュ（CDHash）やバージョン番号は DR に含めない。

| 項目 | Lume 個人版の設計値 |
| --- | --- |
| Bundle ID と署名識別子 | `com.yusukematsumoto.lume` |
| ログインキーチェーン内の証明書名 | `Lume Local Signing` |
| DR | `identifier "com.yusukematsumoto.lume" and certificate leaf = H"<初回証明書のフィンガープリント>"` |
| 標準の配置先 | `/Applications/Lume.app` |

証明書名は検索用。名前が同じでも再発行した証明書は別の署名として扱う。MeetRefs の証明書や秘密鍵は共有しない。対象は個人利用のインストール版。将来の配布用署名への移行は別途設計する。

## 操作と配置手順

[タスク定義](../mise.toml)と[配置スクリプト](../scripts/bundle.sh)で初回導入と更新を共通化した。開発版は `com.yusukematsumoto.lume.dev` で設定を分離する。

| コマンド | 動作 |
| --- | --- |
| `mise run install` | リリース版を作成し、Lume 専用の固定署名で新規配置または更新 |
| `mise run start` | インストール済みの Lume.app を起動 |
| `mise run dev` | 開発版をビルドして起動 |
| `mise run build` / `mise run check` | 開発用の ad-hoc 署名でビルド・検証。インストール版と専用の鍵には触れない |

1. **配置先を確認する。** 任意の配置先は `LUME_APPLICATIONS_DIR` に既存の書き込み可能なディレクトリの絶対パスを指定し、起動時も同じ値を使う。Lume が起動中、同名の別アプリ、シンボリックリンク、既存署名を確認できない場合は更新を止める。
2. **初回だけ署名を準備する。** 既存アプリも専用証明書もないときだけ、コード署名用の自己署名証明書と秘密鍵を作成してログインキーチェーンに保存する。既に証明書があれば再利用する。秘密鍵はリポジトリやアプリに含めず、生成時の一時ファイルは終了時に削除する。システムの信頼設定は変更しない。
3. **更新元を照合する。** 証明書を一意に特定でき、対応する秘密鍵で署名できることを確認する。既存アプリの Bundle ID と署名を検証し、同じ DR を満たす場合だけ更新する。鍵の紛失、重複、署名不一致では原因を表示し、証明書の自動再作成や ad-hoc 署名への切り替えは行わない。
4. **検証後に入れ替える。** 配置先と同じファイルシステムの一時領域で新版を組み立て、DR を明示して署名する。Bundle ID、厳密な署名検証、旧版の DR への適合を確認する。配置直前に起動状態と対象を再確認し、新規なら排他的に配置、更新なら原子的に交換する。旧版を先に削除しない。

MeetRefs には旧 ad-hoc 版からの初回移行処理がある。Lume は最初から固定署名で導入するため、既存の ad-hoc 版を自動で置換する例外は設けない。

## 更新の検証

2026-12-26、macOS 27.3 で既存の専用鍵を使用した。初回の鍵生成は再実行していない。

- [x] 一時配置先を指定して `mise run install` で新規導入。証明書は 1 件、Bundle ID と署名識別子はともに `com.yusukematsumoto.lume`。DR は `identifier "com.yusukematsumoto.lume" and certificate leaf = H"3cee4b64c1e052ebf1e2577b245aa6927a8d6c82"`。
- [x] 同じコマンドで `/Applications/Lume.app` を更新。CDHash は `4bd5647a…` から `f6d50c2e…` に変わり、証明書は 1 件のまま。`codesign -d -r-` の DR が一致し、旧 DR を指定した `codesign --verify --strict -R="$before" /Applications/Lume.app` に成功した。
- [x] 隔離コピーで起動中は配置処理、別署名と鍵なしは署名処理が拒否した。別署名と鍵なしは前後で実行ファイルの SHA-256 が一致し、既存署名の厳密な検証に成功した。鍵なしは一時ホームで再現した。
- [x] 更新前後でシステム連動・アンバーを保持。同じ一時フォルダの JPEG を再度開き、手動レイヤーの露出 +0.50 EV を復元した。保護されたフォルダでの権限ダイアログの有無は未検証。

2026-12-26 に個人版を通常終了して更新し、再起動した。CDHash は `f6d50c2e…` から `6219e1d8…` に変わり、旧版の DR と一致、旧条件での厳密な署名検証に成功した。システム連動・アンバーと現像設定 2 件の SHA-256 を維持した。保護フォルダへの再アクセスは未確認。

固定署名は更新による識別条件の変化を防ぐ。macOS の権限ダイアログが常に省略される保証はない。フォルダの再参照情報や設定の保存は署名とは別に検証する。

参照先　[MeetRefs の署名処理](https://github.com/yusuke-rakus/MeetRefs/blob/0995e34e12c56877cd15a18557ca77aa520b946a/macOS/sign.sh)・[配置処理](https://github.com/yusuke-rakus/MeetRefs/blob/0995e34e12c56877cd15a18557ca77aa520b946a/macOS/install.swift)・[Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

[設計書一覧](README.md) · [Phase 1 に戻る](phase-01-viewer.md)
