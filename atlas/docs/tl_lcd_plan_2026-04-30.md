# Lian Li UNI FAN TL LCD 制御計画 (2026-04-30)

## 1. 目的

CoolerControl で SL V2（4 ファン）の温度連動制御は完了済み。残るは **Lian Li UNI FAN TL LCD**（液晶付きケースファン、ハブ 1 基 + ファン 3 個）の Linux 制御。

最終ゴール: Linux（Ubuntu 24.04）から TL LCD のファン速度・RGB・液晶表示を制御し、再起動／サスペンド／復帰で安定動作。

## 2. 現状

| 項目 | 状態 |
|---|---|
| SL V2 (USB `0cf2:a105`) | CoolerControl + liquidctl 1.16.0 (venv) で 4ch 温度連動制御済み |
| TL LCD ハブ (USB `0416:7372`) | 未制御（liquidctl 未対応） |
| TL LCD 液晶モジュール (USB `04fc:7393` × 3) | 未制御 |
| マザーボード | MEG X670E ACE / Secure Boot 有効 |
| GPU | NVIDIA RTX 4090（NVML 経由でセンサー取得済み） |
| OS | Ubuntu 24.04 / Kernel 6.17 |

## 3. 採用方針

### Phase 1（今回実施）: A 案 — sgtaziz/lian-li-linux 並走

[`sgtaziz/lian-li-linux`](https://github.com/sgtaziz/lian-li-linux)（Rust 製 daemon、MIT、v0.4.8 / 2026-04-25）を CoolerControl と並行稼働させる。

**根拠**:
- TL LCD `0416:7372` を直接サポートする唯一の OSS。Fan 速度・RGB・LCD streaming すべて対応
- CoolerControl は SL V2 のみ握っており、HID デバイスは別 USB ID なので排他競合は起きない
- 両者は完全独立 daemon で共存可能（管理 GUI が 2 つになるのが唯一の欠点）

### Phase 2（将来検討）: B 案 — CoolerControl Custom Device プラグイン化

CoolerControl の gRPC plugin 機構（4.2 で本格化）に乗せて、**TL LCD を CC のカーブから制御できる**ようにする。

**範囲別工数見積もり（経験者ベース）**:
- Fan-only MVP: 3〜5 日 / 500〜700 行
- Fan + RGB: 1〜2 週間
- Fan + RGB + LCD streaming: 3〜4 週間

**Claude Code 駆動なら短縮余地あり**:
- `lianli-devices` crate を `path` 依存で取り込み、`cc-plugin-custom-device` の gRPC 雛形を流用 → ボイラープレートを Claude が大量生成可
- Fan-only MVP なら **1〜2 日**で実機検証まで持っていける可能性あり
- LCD まで含めても、proto 拡張・LCD frame 転送の実装パターンが見えていれば**1 週間程度**は射程内

ただし Phase 1 で「液晶表示を実際どこまで使うか」を見極めてから着手しないと、不要な機能を作る危険あり。

## 4. ハードウェア配線確認（事前）

L-Connect 3 仕様の TL LCD ハブは USB 接続必須：

- ハブ → マザボの内部 9-pin USB 2.0 ヘッダ
- ハブ給電 → SATA か PCIe ペリフェラル電源
- ファン → ハブの 4 ポート（最大 4 系統 × デイジーチェーンで多数台）
- 付属 PWM ケーブル（4-pin ファン）はマザボ同期モード用、A 案では不要（USB 経由で制御）

> 既に Windows L-Connect 3 で動作実績があるので、配線は OK と仮定。

## 5. Phase 1 実施計画（A 案）

### 5-1. 事前バックアップ・確認

```
sudo systemctl status coolercontrold
lsusb | grep -E '0416:7372|04fc:7393'
ls /dev/hidraw* | head -30
```

CoolerControl が SL V2 を引き続き制御していることを確認。TL LCD コントローラ + 液晶モジュールが lsusb に出ることを確認。

### 5-2. ビルド依存パッケージ

```
sudo apt update
sudo apt install -y \
    libhidapi-dev libusb-1.0-0-dev libudev-dev \
    libfontconfig-dev libxkbcommon-dev libwayland-dev \
    libx11-dev libinput-dev libdrm-dev libgl-dev libegl-dev \
    clang cmake pkg-config nasm \
    ffmpeg libavcodec-dev libavformat-dev libswscale-dev libavutil-dev
```

LCD 表示をディスプレイ拡張として扱う場合のみ追加（要調査）:

```
sudo apt install -y libevdi0-dev evdi-dkms
```

> evdi は Secure Boot 環境で署名が必要。`mokutil` で MOK 登録の必要があれば別途対応。

### 5-3. Rust ツールチェーン確認

```
rustup show       # 1.88+ が入っていれば OK
# 入っていなければ:
# curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

### 5-4. リポジトリ取得 & ビルド

```
cd ~/temp/fan
git clone --recurse-submodules https://github.com/sgtaziz/lian-li-linux.git
cd lian-li-linux
cargo build --release
```

ビルド成果物の所在を確認（`target/release/` 以下）。daemon バイナリ名は要確認（推定 `lianli-daemon`）。

### 5-5. udev rules 配置

```
ls packaging/udev/         # ファイル名確認
sudo cp packaging/udev/99-lianli.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger
```

これにより HID デバイスへの非 root アクセスが可能になり、systemd --user で daemon を動かせる。

### 5-6. 動作確認（フォアグラウンド起動）

systemd に乗せる前に、フォアグラウンドで起動してログを確認：

```
./target/release/lianli-daemon       # 正確なバイナリ名は要確認
```

別端末で：

```
ls $XDG_RUNTIME_DIR/lianli-daemon.sock     # IPC ソケット存在確認
./target/release/lianli-cli list           # デバイス一覧（CLI 名は要確認）
```

TL LCD ハブと 3 つの液晶モジュールが認識されること、`set_port_speed` 等で速度が変わることを確認。

### 5-7. 設定ファイル配置

`~/.config/lianli/config.json`（要 README 確認）に：
- カーブ（CPU + GPU 温度から duty を決定）
- LCD 表示内容（最初は静的でよい）
- RGB プロファイル

```
mkdir -p ~/.config/lianli
# サンプル config を repo から取得して編集
```

カーブは CC の SL V2 と揃える: 40°C 25% / 55°C 35% / 70°C 50% / 80°C 75% / 88°C 100%。

### 5-8. systemd 永続化

ユーザーセッションで動かす:

```
mkdir -p ~/.config/systemd/user
# unit ファイルが repo に同梱なら cp、なければ自作
systemctl --user daemon-reload
systemctl --user enable --now lianli-daemon.service
loginctl enable-linger $USER       # ユーザーログアウト後も起動継続
```

> root daemon として `/etc/systemd/system/` に置く方が確実な場合もある。LCD streaming は GUI セッションのフレーム取得を伴うことがあるので、system service と user service の使い分けは README で確認。

### 5-9. CoolerControl との共存確認

```
sudo systemctl restart coolercontrold
sudo journalctl -u coolercontrold -n 50 --no-pager | grep -iE 'lian|hid|0416|0cf2'
```

CoolerControl が SL V2 のみ握り続けていること、TL LCD のハブ・液晶を新たに掴もうとしていない（あるいは掴めずスキップしている）ことを確認。

### 5-10. 永続性検証

- 再起動後に両 daemon が正常起動するか
- サスペンド → 復帰でファン速度・LCD 表示が復元するか
- USB 抜き差しでハングしないか
- Secure Boot 環境下で udev rules が効くか

## 6. 想定タイムライン

| ステップ | 想定時間 |
|---|---|
| 5-2 〜 5-4（依存導入・ビルド） | 30〜60 分 |
| 5-5 〜 5-7（rules・初期動作確認・config） | 30〜60 分 |
| 5-8 〜 5-9（systemd・共存確認） | 30 分 |
| 5-10（永続性検証） | 30 分 + 翌日の再起動確認 |
| **合計** | **2〜3 時間 + 翌日の再確認** |

## 7. リスク・注意事項

| リスク | 対策 |
|---|---|
| ビルド失敗（依存欠落） | Cargo エラーから不足パッケージを特定、apt install で補充 |
| Secure Boot で evdi が署名拒否 | LCD streaming を諦めて静的表示に切替 / MOK 登録 / Secure Boot 一時無効化 |
| HID 排他で sgtaziz daemon が起動失敗 | 他に握っているプロセスを `sudo fuser /dev/hidraw*` で特定。Wine/L-Connect が動いていないか確認 |
| 液晶の表示崩れ・遅延 | sgtaziz の Issue を検索、frame rate を下げる、静的画像に切替 |
| サスペンド復帰で液晶が消える | systemd の `Restart=on-failure` + `WantedBy=suspend.target` で復帰スクリプト |
| ファーム書き換えが必要な機能（初回） | Windows L-Connect 3 でファーム最新化済みかを事前確認。未済なら一度 Windows 起動 |
| sgtaziz の breaking change | git のタグで v0.4.8 を固定 / fork で vendor |

## 8. ロールバック手順

A 案を入れて問題が起きた場合:

```
systemctl --user disable --now lianli-daemon.service
sudo rm /etc/udev/rules.d/99-lianli.rules
sudo udevadm control --reload
rm -rf ~/.config/lianli ~/temp/fan/lian-li-linux
sudo apt purge -y evdi-dkms          # 入れた場合のみ
```

CoolerControl と SL V2 制御は変更していないので影響なし。TL LCD は L-Connect 3 のデフォルト動作（ハブ最後の指令を保持 or マザボ同期）に戻る。

## 9. Phase 2（将来 / B 案: CC plugin 化）の事前メモ

Phase 1 で TL LCD 動作確認後、「CC のカーブで TL FAN も動かしたい」「液晶は最低限でよい」と判断したら Phase 2 着手。

### 設計方針

```
[CC daemon] --gRPC--> [自作 cc-plugin-lianli-tl] --import--> lianli-devices::tl_fan
```

- `lianli-devices` crate を `path` or `git` 依存で取り込み、TL LCD プロトコル実装を再利用
- `cc-plugin-custom-device`（GitLab `coolercontrol/cc-plugins`）の Rust 雛形を流用して gRPC server を実装
- CC の Device Service タイプとして登録、温度ソース受信 → duty 計算 → `tl_fan::set_port_speed` 呼び出し

### MVP スコープ（最初の実装）

- Fan 速度設定（4 ポート × duty 0-100%）
- Fan RPM 読み取り（CC の Sensors タブに表示）
- 液晶は **静的画像 1 枚を起動時に焼く**だけ（動画/動的更新は対象外）
- RGB は範囲外（A 案の sgtaziz GUI で別途設定 → ハブが保持、と割り切る選択肢）

### 着手前確認事項

1. `cc-plugins/proto/*.proto` の channel type 一覧（lighting/lcd の有無）
2. `cc-plugin-custom-device` のコードを clone してビルド可能か
3. sgtaziz `lianli-devices` を crate として import する際のライセンス・依存解決
4. HID 排他: A 案 daemon を停止して B 案 plugin に握らせる運用設計

### Claude Code 活用での想定工数

| ターゲット | 経験者単独 | Claude Code 駆動 |
|---|---|---|
| Fan-only MVP | 3〜5 日 | **1〜2 日**（雛形・proto 解釈・USB ハンドシェイク・テストを高速化） |
| Fan + 静的 LCD | 1 週間 | **2〜3 日** |
| Fan + 動的 LCD | 3〜4 週間 | **1〜2 週間** |

ボイラープレート量が多く、proto/HID プロトコル/USB バルク転送のパターンマッチが効く領域なので Claude Code との相性は良好と推定。

### Phase 2 の決断ポイント

A 案で 1〜2 週間運用してから判断:
- **CC のカーブを TL LCD でも使いたい** → Phase 2 着手
- **A 案で完全に満足、液晶は固定で OK** → Phase 2 不要
- **液晶もちゃんと動的に使いたい** → A 案継続のまま B 案は控える（コスパ悪い）

## 10. 参考リンク

- [sgtaziz/lian-li-linux](https://github.com/sgtaziz/lian-li-linux)
- [sgtaziz tl_fan.rs](https://github.com/sgtaziz/lian-li-linux/blob/main/crates/lianli-devices/src/tl_fan.rs)
- [CoolerControl Plugins docs](https://docs.coolercontrol.org/automation/plugins.html)
- [cc-plugin-custom-device (GitLab)](https://gitlab.com/coolercontrol/cc-plugin-custom-device)
- [Lian Li UNI FAN TL LCD product page](https://lian-li.com/product/uni-fan-tl-lcd/)
- 既存メモ: `~/temp/fan/fan_control_plan_2026-04-26.md`（SL V2 用、完了済み）
