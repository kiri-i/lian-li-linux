# Lian Li UNI FAN SL V2 制御 現状と計画 (2026-04-30 更新)

前提メモ: `codex_liquidctl_fan_control_handoff.md` (2026-04-18)
初版: 2026-04-26（Codex (gpt-5.5) 2 回レビュー実施）
更新: 2026-04-30（セッション再開時の状況確認・実機 GPU 構成判明・Phase C 完了確認、Codex 追加レビュー反映）

## ゴール

Ubuntu 上で **CPU/GPU 温度に連動したファンカーブで Lian Li UNI FAN SL V2 を制御する**。
Linux 起動時に自動適用、再起動・スリープ復帰後も安定して動く状態にする。
Python 依存はシステム管理を汚さず、明示的な隔離下に置く。

## 進捗（時系列）

### Phase 0: 環境確認（完了）
- Ubuntu 24.04.4 LTS (noble), Python 3.12 (`/usr/bin/python3.12`)
- `liquidctl 1.13.0-2` (apt) は SL V2 (`0cf2:a105`) 未対応で死蔵
- `sensors`: `k10temp Tctl`, `amdgpu edge` が温度ソースとして利用可能（Mix Profile に使える）
- **`python3.12-venv` apt package は導入しない**。venv 作成は `uv venv --python /usr/bin/python3.12 --seed` で代替する（system Python の追加 apt package を増やさない方針。2026-04-30 のセッションで判断）

### Phase 1: 検証用 venv 構築（完了・温存）
- `/home/kiri/temp/fan/.venv-liquidctl/` (Python 3.11) に PyPI `liquidctl 1.16.0` + `hidapi 0.15.0` を `uv` で導入
- 公式 udev rules を `/etc/udev/rules.d/71-liquidctl.rules` に設置、再起動で sudo 不要化を確認
- sudo なしで `liquidctl list/status/set` 動作確認
- 応急処置として Fan 1, Fan 2 を `liquidctl set fanN speed 30` で FIXED 30% にして静音化（NVRAM 永続化）
- **位置づけ: 検証・緊急用。temp 配下なので本番経路にはしない**

### Phase 2: CoolerControl 導入（完了したが致命的不具合発生）
Cloudsmith 公式リポジトリから:
- `coolercontrol 4.2.1`
- `coolercontrold 4.2.1`
- `liquidctl-git 1.17.0.dev3+g6227bbf`

を `apt install` で導入し、`coolercontrold` を起動。

**結果**: 起動直後にファンが全開化、`coolercontrold` が下記エラーを毎秒大量発生:

```
Error getting status from device #1: Liqctld Request failed with status:502 Bad Gateway -
Body: Unexpected Device communication error:
'hidraw.device' object has no attribute 'get_input_report'
```

- `/usr/bin/liquidctl status` 単独でも同じエラー → liquidctl 側の問題と切り分け
- 原因: **liquidctl 1.17.0.dev3 の Lian Li Uni ドライバが hidraw バックエンドで `get_input_report()` を呼ぶが、`hidraw.device` クラスにこのメソッドが存在しない**
- venv の 1.16.0（hidapi バックエンド）では `get_input_report` が実装されているため正常動作する

ファン全開化の理由: `coolercontrold` 起動時に Lian Li デバイスを初期化し、全チャネルを AUTO (PWM Sync) に戻したため。BIOS が ~100% PWM を送っている結果。

**この時点の状態 (2026-04-26)**: `coolercontrold` を `systemctl stop` で停止、venv liquidctl で Fan 1/2 を再び FIXED 30% に書き戻して静音化済み (~720 rpm)。
（→ 2026-04-30 の最新状況は Phase 5 を参照）

### Phase 3: 構造調査（完了）

`coolercontrold` の内部構造を解析:

- `coolercontrol-liqctld` apt パッケージ（Python 製の liquidctl ラッパー）は **未インストール**にも関わらず liqctld 通信を試みる
- `dpkg -L coolercontrold` に Python ファイルは無い
- `strings /usr/bin/coolercontrold` に `#! /usr/bin/env python3` シェバング、`127.0.0.1`, `Connection: keep-alive`, `/handshake`, `GET/devices/{}/legacy690` 等の HTTP 通信文字列、Verifying Python environment...
- `coolercontrold[PID]` の子プロセスとして `python3 -q` を spawn

→ **`coolercontrold` (Rust) は埋込 liqctld スクリプトを内蔵し、それを system の `/usr/bin/python3` で spawn して HTTP 経由で叩く設計**

上流確認 (Codex 経由): CoolerControl 4.2.1 では `coolercontrol-liqctld` は `Conflicts/Replaces` 扱い。3.0.0 以降 liqctld は coolercontrold に埋込済 (上流 MR 340)。

`/etc/coolercontrol/config.toml` には Python パスを差し替えるオプション無し。

### Phase 4: 解決方針の策定と Codex レビュー（完了）

#### 採用方針: systemd drop-in による PYTHONPATH 注入

`coolercontrold` の systemd unit に drop-in を入れて、spawn 先の Python に**先頭 sys.path として隔離 venv の site-packages を見せる**。

```
[Service]
Environment="PYTHONPATH=/opt/coolercontrol-liqctld-venv/lib/python3.12/site-packages"
```

期待動作:
- 埋込スクリプトの `import liquidctl` が venv 側 1.16.0 を引く（system よりも先頭優先）
- `import hid` (hidapi) も venv 側
- `import fastapi` / `uvicorn` / `setproctitle` 等は venv に無いので system dist-packages にフォールバック

#### Codex レビューでの確認事項

技術的成立は確認:
- Codex が実機 `/usr/bin/python3` で sys.path 順を確認し、`PYTHONPATH` が `/usr/local/lib/python3.12/dist-packages` および `/usr/lib/python3/dist-packages` より先に入ることを実測
- 上流ソース `liqctld_service.rs:72` で `Command::new(cmd).envs(child_envs())` を使い `env_clear()` していないため、systemd unit の環境変数が確実に継承される
- uv venv は「隔離実行環境」ではなく「root daemon に先読みさせる site-packages container」として使う、という認識で正しい

#### Codex に指摘された修正必須点

1. **venv は user 所有ではなく root 所有にすべき**
   - 当初案: `chown $USER:$USER /opt/coolercontrol-liqctld-venv`
   - 問題: root daemon が user 書き込み可能な Python code/native `.so` を import する経路になり、**実質 user → root のコード実行経路**
   - 修正: `root:root` 所有 + `chmod -R go-w` で hardening

2. **`liquidctl-git` は削除する**
   - 当初検討: 残して fallback とする
   - 指摘: liquidctl-git 1.17.0.dev3 自体が hidraw で死ぬ。system の `python3-hid`/`hidraw` には `get_input_report` 不在。fallback してもまた壊れる
   - 修正: 失敗時は黙って動かず明示的に死ぬ方が運用上まし → `apt remove liquidctl-git`

3. **更新時の atomicity 配慮**
   - `pip/uv` の install は完全 atomic update ではない
   - daemon が import 中にファイル差し替えで race の可能性
   - 推奨運用: 新 venv を別ディレクトリに作成 → 動作確認 → symlink 切替 → daemon restart

4. **検証用ログ**
   - drop-in に一時的に `LIQUIDCTL_LOG=DEBUG` を追加すると追跡しやすい (公式 docs)

5. **「uv 管理」の意味の見直し**
   - venv は隔離実行環境ではなく「root 所有の site-packages container」として使う
   - 結果として「uv 管理」より「root 所有の隔離 site-packages」と捉え直す
   - `uv venv` でも `python3 -m venv` でも結果は同じ
   - 更新も sudo 必要なため、user 主導の uv ワークフローのメリットは事実上消える

### Phase 5: 状況再確認 (2026-04-30)

セッション再開時の実態:

- `coolercontrold` 4.2.1 は active/enabled。2026-04-30 09:54 のブートで起動完了している
- 502 エラーループは消失している。理由は計画書時点と異なり、**`liquidctl-git` が apt から既に削除されており呼び出し先が無いため**（Phase C 相当が既に完了）
  - 起動ログに `liquidctl system Python package not found.` → SL V2 検出を諦めて初期化完了
  - `Initialized Service Plugin Devices: {}` で SL V2 は CoolerControl 管理外（fail-silent 状態）
- system 側 `liquidctl` は完全に不在。`dpkg -l` で残っているのは `coolercontrol` / `coolercontrold` のみ
- 検証用 `/home/kiri/temp/fan/.venv-liquidctl/bin/liquidctl` は v1.16.0 のまま動作確認可
- venv liquidctl から `status` で SL V2 が見え、Fan 1/2 は 255/240 rpm（再起動後の自然な PWM 入力下の静音帯）
- **実機 GPU 構成判明**: メインは **NVIDIA GeForce RTX 4090** (NVML 経由 / `GPU Temp`)。`amdgpu` は AM5 iGPU。
  - 計画書 Phase E のカーブ温度ソースを `max(CPU Tctl, GPU edge)` から `max(CPU Tctl, NVIDIA GPU Temp)` に修正

結論: 計画書の方針はそのまま有効。Phase A・B・D・E・F・G を順次投入する。Phase C は不要。

#### 2026-04-30 実行時の追加判断

1. `sudo /usr/bin/python3.12 -m venv` 実行時に `ensurepip is not available` で失敗（`python3.12-venv` apt package 不在）。user 提案により **uv venv 採用に切り替え**（system に apt package を増やさない方針）。Codex 追加レビューを経て Phase A を `uv venv --seed` 版に確定。失敗 venv の残骸 `/opt/coolercontrol-liqctld-venv/` は `sudo rm -rf` で完全削除（apt 側は無汚染を確認済）。

2. uv venv 作成成功後の pip install で `crcmod==1.7`（liquidctl の依存）が `--only-binary=:all:` 制約により失敗（PyPI に crcmod 1.7 の wheel が存在しない）。**`--no-binary=crcmod` で crcmod のみ source build を例外許可** に修正。system には gcc + python3.12-dev 等の build deps が既に揃っていることを確認済（`.venv-liquidctl` で過去に source build 成功実績あり）。

## 採用する最終構成

```
[/opt/coolercontrol-liqctld-venv]  ← root 所有, mode go-w
  python3.12 venv (隔離 site-packages container)
  └── liquidctl 1.16.0 (PyPI, hidapi backend で動作)
  └── hidapi (PyPI)

[/etc/systemd/system/coolercontrold.service.d/override.conf]  ← root 所有
  Environment="PYTHONPATH=/opt/coolercontrol-liqctld-venv/lib/python3.12/site-packages"

[システム]
  coolercontrold (apt 4.2.1) — そのまま使う
    起動時に内部 Python スクリプトを spawn
    → spawn された python3 が PYTHONPATH 経由で venv の liquidctl 1.16.0 を import
    → hidapi バックエンドで Lian Li Uni SL V2 を制御

  liquidctl-git (apt) — 削除済（2026-04-30 確認。再導入されないよう監視）
  liquidctl (apt 1.13.0) — 削除済（liquidctl-git 導入時に置換、その後 liquidctl-git も削除）
  python3-fastapi / python3-uvicorn / python3-setproctitle — system 依存。残置
  udev rules /etc/udev/rules.d/71-liquidctl.rules — そのまま継続

[/home/kiri/temp/fan/.venv-liquidctl]  ← user 所有, Python 3.11
  検証・緊急用。本番経路ではない。temp 配下のままで構わない。
```

## 現状との差分（このタスクで何が変わるか）

| 対象 | 現状 (2026-04-30) | タスク完了後 |
|------|------|-------------|
| Lian Li Fan 1/2 制御元 | NVRAM 残値 + 自然な PWM 入力で 255/240 rpm | CoolerControl のカーブで温度連動 |
| `coolercontrold` 状態 | active/enabled だが SL V2 は管理外 (`Service Plugin Devices: {}`) | active かつ SL V2 を制御下に取り込み済 |
| 本番制御の liquidctl | system に存在せず fail-silent 状態（venv 1.16.0 は手動操作用） | `/opt/.../venv` の 1.16.0 が PYTHONPATH 経由で coolercontrold から見える |
| system 側 liquidctl | **削除済**（Phase C 相当完了） | 削除のまま維持 |
| 新規ファイル | 無し | `/opt/coolercontrol-liqctld-venv/`, `/etc/systemd/system/coolercontrold.service.d/override.conf` |
| temp venv | `/home/kiri/temp/fan/.venv-liquidctl/`（応急用）| 同左、用途維持 |
| BIOS ファンカーブ | 通常運用では不問。ただし AUTO/PWM Sync に戻った瞬間の回転数には影響 | 通常運用では CoolerControl 管理。初期化/ロールバック時の保険として極端な全開設定は避ける |

## 残作業

### A. venv 構築（root 必要）

`python3.12-venv` apt package を導入せず、`uv venv` で `/usr/bin/python3.12` ベースの venv を作る方針。`coolercontrold` が spawn する `/usr/bin/python3` 系と ABI を合わせるため `--python /usr/bin/python3.12` で base interpreter を固定する。

uv 0.9.7 の `--seed` は実測上 venv に **pip のみ** 投入する（setuptools/wheel は入らない / Codex 2026-04-30 確認）。`--only-binary=:all:` は将来 hidapi の wheel が消えた際に source build に落ちて build deps 不足で半端に失敗するのを避ける目的で残す。`hidapi` も版固定。

ただし `crcmod==1.7`（liquidctl の依存）は **PyPI に wheel が存在しない**ため、`--no-binary=crcmod` で crcmod だけ source 許可を明示する。system には `build-essential` / `python3.12-dev` / `libpython3.12-dev` / gcc 13.3.0 が既に揃っており、source build は成功する（検証用 `.venv-liquidctl` でも `_crcfunext.cpython-*-x86_64-linux-gnu.so` が build 済みなのを確認）。

`/home/kiri/.local/bin/uv` は user 所有 binary。本セットアップでの sudo 実行は 1 回限りなので user uv を直接呼ぶ。気になる場合は事前に `sudo install -o root -g root -m 0755 /home/kiri/.local/bin/uv /usr/local/bin/uv` で root 所有コピーを作って `/usr/local/bin/uv` を使う代替も可（後者では実行後の `chown root:root` 効果が初手から効く）。

```
sudo rm -rf /opt/coolercontrol-liqctld-venv  # 旧 venv / 失敗時の残骸を完全に消す
sudo /home/kiri/.local/bin/uv venv --python /usr/bin/python3.12 --seed /opt/coolercontrol-liqctld-venv
sudo /opt/coolercontrol-liqctld-venv/bin/python -m pip install --only-binary=:all: --no-binary=crcmod 'liquidctl==1.16.0' 'hidapi==0.15.0'
sudo chown -R root:root /opt/coolercontrol-liqctld-venv
sudo chmod -R go-w /opt/coolercontrol-liqctld-venv
sudo /opt/coolercontrol-liqctld-venv/bin/liquidctl --version  # v1.16.0 が出れば成功
```

uv のキャッシュは `/root/.cache/uv` に download artifact が残るが、運用上の懸念は小さく必須ではない（必要なら `sudo rm -rf /root/.cache/uv` で消せる）。venv 更新時の運用は計画書「運用ルール」を維持（uv 移行後も新ディレクトリ → 動作確認 → 切替 のフローは有効）。

### B. systemd drop-in 設置（root 必要）

drop-in 内容:
```ini
[Service]
Environment="PYTHONPATH=/opt/coolercontrol-liqctld-venv/lib/python3.12/site-packages"
# 検証期間中のみ:
# Environment="LIQUIDCTL_LOG=DEBUG"
```

下書きは `/home/kiri/temp/fan/coolercontrold-override.conf` に作成済（2026-04-30、検証用に `LIQUIDCTL_LOG=DEBUG` 入りの版）。Phase G 完了後にこの行を削除した上で再 install する。user 側で install:
```
sudo mkdir -p /etc/systemd/system/coolercontrold.service.d
sudo install -m 0644 /home/kiri/temp/fan/coolercontrold-override.conf \
  /etc/systemd/system/coolercontrold.service.d/override.conf
```

### C. liquidctl-git 削除（完了済 / 2026-04-30 確認）

2026-04-30 時点で `liquidctl-git` は apt から既に削除されており（`dpkg -l` に存在せず、`liquidctl` コマンドも system PATH に無い）、当該 Phase は不要。

CoolerControl 起動ログにも `liquidctl system Python package not found.` が出ており、削除されている事実と整合する。今後 apt の依存関係再解決等で再度入ってきた場合のみ再削除する:

```
sudo apt remove -y liquidctl-git
```

apt pin は積極的にはしない（将来 fixed 版が出たときの移行で自分の罠になる）。代わりに apt upgrade 前にドライラン確認:

```
sudo apt upgrade -s | grep -E 'liquidctl|liquidctl-git' || echo "OK: liquidctl 系の再導入なし"
```

### D. デーモン再起動と動作確認（root 必要）

**重要**: 現状 `coolercontrold` は active なので `start` では drop-in が反映されない。必ず `restart` する。
さらに、`restart` で SL V2 を**初めて** CoolerControl 管理下に取り込む瞬間に initialize/AUTO に振れて全開化する可能性があるため、別ターミナルに緊急復旧コマンドを準備してから踏み込む。

事前準備（別ターミナル A、コピペで打てる状態にしておくだけ）:

```
sudo systemctl stop coolercontrold
sudo /home/kiri/temp/fan/.venv-liquidctl/bin/liquidctl set fan1 speed 30
sudo /home/kiri/temp/fan/.venv-liquidctl/bin/liquidctl set fan2 speed 30
```

本実行（ターミナル B）:

```
sudo systemctl daemon-reload
sudo systemctl restart coolercontrold
sudo journalctl -u coolercontrold -n 80 --no-pager -l
```

restart 後 30〜60 秒は RPM とログを監視:
- ファンが全開化したら即座にターミナル A の復旧コマンドを実行
- ログに `Liqctld Request failed` / `Bad Gateway` / `get_input_report` が再発しないこと
- SL V2 が `Initialized Service Plugin Devices` に出ていること

その後、CoolerControl GUI 側で Fan 1/2 を「Manual / Fixed」モードに、続いて Mix Profile で温度連動カーブ（Phase E）を設定する。

### E. CoolerControl GUI でカーブ設定

実機 GPU 構成: メイン熱源は **NVIDIA GeForce RTX 4090** (NVML 経由 / `GPU Temp`)、`amdgpu` は AM5 iGPU。
制御の主入力は **`max(CPU Tctl, NVIDIA GPU Temp)`** に変更する（iGPU 側の `amdgpu/temp1` は熱源として軽微で参照不要）。

検証時は `GPU Temp Hotspot` も併せて確認する。RTX 4090 は hotspot だけ高く出るケース（hotspot - GPU Temp の差が 15〜25℃ 以上）があるため、もし乖離が大きいようなら制御入力を `max(CPU Tctl, NVIDIA GPU Temp, NVIDIA GPU Temp Hotspot)` に拡張する判断を後追いで行う。

カーブは 4090 のケース排熱を意識して中盤を少し早めた版を採用:

| 温度 | Fan duty |
|------|----------|
| ~40°C | 25% |
| ~55°C | 35% |
| ~70°C | 50% |
| ~80°C | 75% |
| ~88°C 以上 | 100% |

### F. 負荷試験

`stress-ng --cpu $(nproc) --timeout 120s` などで Tctl 上昇 → RPM 追従確認。
別ターミナルで `watch -n 1 sensors` と venv liquidctl での `status` 監視（CoolerControl 動作中の `status` は短時間に留める）。

### G. 永続化と境界条件確認

- OS 再起動して自動適用されるか
- 起動直後の数秒間に AUTO 振れで全開化しないか
- スリープ→レジューム後にカーブ再適用されるか
- `journalctl -u coolercontrold -b` でエラー有無

## 運用ルール

- 通常運用: ファン制御は CoolerControl のみ。venv liquidctl は触らない
- 手動で `liquidctl set/initialize` を打つ場合: 必ず `sudo systemctl stop coolercontrold`
- venv 更新時:
  1. 新ディレクトリに新 venv を構築
  2. `liquidctl status` で動作確認
  3. `sudo systemctl stop coolercontrold` してから symlink 切替もしくはディレクトリ差し替え
  4. `sudo systemctl start coolercontrold`

## ロールバック手順

drop-in だけ戻す:
```
sudo rm /etc/systemd/system/coolercontrold.service.d/override.conf
sudo rmdir /etc/systemd/system/coolercontrold.service.d 2>/dev/null
sudo systemctl daemon-reload
sudo systemctl restart coolercontrold
```
※ liquidctl-git も無い状態だと CoolerControl は SL V2 を制御不能になる。

CoolerControl 全削除:
```
sudo systemctl disable --now coolercontrold
sudo apt remove coolercontrol coolercontrold
sudo apt autoremove
sudo rm /etc/apt/sources.list.d/coolercontrol-coolercontrol.list
sudo rm /usr/share/keyrings/coolercontrol-coolercontrol-archive-keyring.gpg
sudo rm -rf /opt/coolercontrol-liqctld-venv
sudo rm -rf /etc/systemd/system/coolercontrold.service.d
sudo apt update
```

完全に振り出しに戻す:
- 上記 + venv liquidctl から `liquidctl initialize` で AUTO (PWM Sync) に戻す
- 必要なら BIOS ファンカーブ調整

## 既知のリスク

- **起動直後のレース**: `coolercontrold` 起動前は NVRAM 残値で回る。CoolerControl が初期化時に AUTO に振る挙動が出ると一瞬全開化する可能性あり (G で実測)
- **kernel 更新**: USB HID 自体は壊れにくい。`amdgpu`/`k10temp` のセンサー名や hwmon 番号変化で CoolerControl のセンサー紐付けがズレる可能性
- **Tctl の特性**: AMD k10temp の Tctl は冷却制御用の値で実温度と乖離あり。静音重視なら hysteresis を厚めに (CoolerControl Function 設定)
- **liquidctl 上流バグ**: 1.17.0 では SL V2 の hidraw 経路にバグあり。1.16.0 stable 固定で逃げる。stable 1.17.0 リリース時に再評価
- **依存破綻**: `python3-fastapi` 等が apt で削除されると埋込 liqctld が起動失敗する。自動 autoremove で消えないか要監視
- **NVIDIA/NVML 経路停止**: NVIDIA ドライバ更新・kernel 更新・Secure Boot/MOK 不整合で NVML が初期化できないと、GPU 温度ソースが消える可能性がある。更新後は `journalctl -u coolercontrold -b` と GUI 上の `GPU Temp` の表示有無を確認する
- **CoolerControl 4.x minor 更新**: 内蔵 liqctld の Python 起動方法・`import` 順・依存パッケージが変わると `PYTHONPATH` 注入が効かなくなる可能性がある。更新後は SL V2 が `Service Plugin Devices` に出るか確認する
- **PYTHONPATH 注入の副作用**: `coolercontrold` から spawn される Python 子プロセス全体に venv site-packages が先頭注入される。現状は `liquidctl`/`hid` のみを置く前提で、venv に `fastapi` / `uvicorn` 等を入れると system 依存を上書きする。venv 内に余分な package を増やさない
- **hidapi wheel 依存**: 将来 hidapi が wheel で入らず source build に切り替わると root 環境で build deps 不足で更新失敗する可能性がある。`hidapi==0.15.0` 固定 + `--only-binary=:all:` で明示的に失敗させる
- **Suspend/Resume**: レジューム後に USB HID デバイス番号や権限状態が変わると liqctld が再接続できない可能性がある。レジューム直後の RPM・`Service Plugin Devices`・journal を確認する
- **Super-I/O 自動検出**: Secure Boot 有効環境では CoolerControl の Super-I/O kernel ドライバ自動検出は無効化される（起動ログ確認済）。motherboard fan / hwmon を併用する案は弱くなる前提で計画する

## 代替案検討（不採用）

- **`coolercontrol-liqctld` を入れる**: 4.2.1 では `Conflicts/Replaces` 扱いで併存不可。上流方針として coolercontrold に埋込済
- **system 側 liquidctl を 1.16.0 stable に差し替え**: apt 管理外で `/usr/lib/python3/dist-packages` を上書きすることになり管理悪化
- **環境変数で hidapi バックエンド強制**: liquidctl のコード上、そのような env は無い。`liquidctl.driver.usb` は hidraw が import できればそれを優先する
- **`fan2go` / `thinkfan` / `fancontrol`**: hwmon の `pwmN` 前提で USB ハブには不向き
- **自作 systemd timer + `liquidctl set`**: GUI/カーブ編集/復帰処理を自作する負債

## 参考リンク

- liquidctl: https://github.com/liquidctl/liquidctl
- Lian Li Uni ドライバ: https://github.com/liquidctl/liquidctl/blob/v1.16.0/docs/lianli-uni-guide.md
- CoolerControl: https://gitlab.com/coolercontrol/coolercontrol
- CoolerControl Debian/Ubuntu インストール: https://docs.coolercontrol.org/installation/debian.html
- liqctld 埋込化 MR: https://gitlab.com/coolercontrol/coolercontrol/-/merge_requests/340
- CoolerControl logs/debugging: https://docs.coolercontrol.org/wiki/logs-debugging.html
- k10temp kernel docs: https://docs.kernel.org/hwmon/k10temp.html
