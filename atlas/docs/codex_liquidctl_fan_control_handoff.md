# Ubuntu ファン制御 調査引き継ぎメモ

## 目的
Ubuntu 環境で、内部 USB 接続のファンコントローラが正しく認識・制御されているかを確認したい。
特に、高負荷時にファン回転数が自動で上がるかを確認したい。

## 背景
- Windows では専用アプリから制御しているタイプのファンが付いている想定
- Ubuntu では低速では回っているが、高負荷時に追従して上がるか不明
- 標準の `sensors` では温度は見えるが、ファン回転数や PWM は見えていない

## 現在の仮説
- ファンはマザーボード標準の hwmon 経由ではなく、USB 接続の専用コントローラ経由で動いている可能性が高い
- Lian Li UNI FAN SL V2 系のコントローラが USB に見えている
- ただし `liquidctl` では認識できていない
- `liquidctl` の導入方法や版が不自然で、対応不足または壊れたインストールの可能性がある

## 実行済みコマンド
```bash
sensors
lsusb
for h in /sys/class/hwmon/hwmon*; do
  echo "== $h =="
  cat "$h/name" 2>/dev/null
  ls "$h" | grep -E 'fan|pwm'
done
liquidctl --version
liquidctl list
sudo liquidctl initialize all
liquidctl status
```

## 観測結果

### sensors
- CPU 温度は見える
- AMD GPU 温度は見える
- NVMe、NIC、Wi-Fi、SPD 温度も見える
- `fan1` `fan2` `fan*_input` `pwm*` は一切見えない

抜粋:
```text
amdgpu-pci-1500
Adapter: PCI adapter
edge:         +46.0°C
PPT:          12.24 W

k10temp-pci-00c3
Adapter: PCI adapter
Tctl:         +74.1°C
Tccd1:        +71.5°C
Tccd2:        +42.8°C
```

### lsusb
重要そうなデバイス:
```text
Bus 001 Device 005: ID 1462:7d69 Micro Star International MYSTIC LIGHT
Bus 003 Device 015: ID 0cf2:a105 ENE Technology, Inc. LianLi-UNI FAN-SL V2-v0.7
Bus 003 Device 010: ID 0db0:56d4 Micro Star International MSI-Power
```

### /sys/class/hwmon
- `fan` や `pwm` を持つ hwmon デバイスは見つからない
- 見えているのは `enp6s0` `nvme` `mt7921_phy0` `amdgpu` `k10temp` `spd5118` などのみ

### liquidctl
```text
liquidctl --version
liquidctl v0.0.0-unknown (Linux-6.17.0-20-generic-x86_64-with-glibc2.39)
```

```text
liquidctl list
<何も出ない>
```

```text
sudo liquidctl initialize all
ERROR: no device matches available drivers and selection criteria
```

```text
liquidctl status
ERROR: no device matches available drivers and selection criteria
```

## ここまでの解釈
- USB には Lian Li UNI FAN SL V2 と見える機器が存在する
- しかし `liquidctl` はその機器を検出していない
- `liquidctl v0.0.0-unknown` は通常の配布版の見え方としては不自然
- バージョン不足、壊れたインストール、ソースビルド由来のメタデータ欠落、あるいはドライバ未対応の可能性がある

## 調べてほしいこと

### 優先度高
- `liquidctl v0.0.0-unknown` の原因
- Ubuntu 上で入っている `liquidctl` の実体確認
  - apt 由来か
  - pip 由来か
  - パス競合がないか
  - どの実行ファイルが呼ばれているか
- Lian Li UNI FAN SL V2 を認識させるために必要な最小構成
- いまの環境で `liquidctl` を正しい方法で入れ直す手順

### 次点
- `liquidctl list --debug` で何が見えるか
- HID デバイスとしては見えているが、ドライバにマッチしていないだけなのか
- MSI マザーボード側の hwmon ドライバ不足で見えていない系統があるか
- 必要なら `CoolerControl` での認識可否

## Codex にやってほしい作業
1. `which liquidctl`
2. `type -a liquidctl`
3. `dpkg -l | grep liquidctl`
4. `apt policy liquidctl`
5. `python3 -m pip show liquidctl`
6. `pipx list`
7. `head -n 5 $(which liquidctl)`
8. `liquidctl --version`
9. `sudo liquidctl list --debug`
10. 必要なら、隔離環境で新しい `liquidctl` を入れて再確認

## 補足
- 目的は RGB 制御ではなく、まずファンの監視と高負荷時の回転追従確認
- 現時点では Ubuntu 標準の `sensors` や hwmon からはファン回転数が取れていない
- 温度だけは取れているので、冷却が全く効いていないとは限らない
- ただし、Linux 側から挙動を確認できない状態は残っている

## Codex 追加調査 (2026-04-18)

### 実体確認
- `which liquidctl` は `/usr/bin/liquidctl`
- `dpkg -l | grep -i liquidctl` では Ubuntu パッケージ `1.13.0-2` が入っている
- ただし `/usr/lib/python3/dist-packages/liquidctl-0.0.0.dist-info/` が入っており、
  `python3 -c "import importlib.metadata as m; print(m.version('liquidctl'))"` は `0.0.0`
- `python3 -c "import liquidctl; print(liquidctl.__version__)"` も `0.0.0-unknown`
- `setuptools_scm` は未導入で、実行時に正しい版文字列へ復元もできていない

### 追加観測
- `liquidctl list --debug` では USB/HID の列挙自体はできている
- その中に `0cf2:a105` が見えているため、少なくとも Linux 側でデバイス消失はしていない
- `lsusb -vt` でも `Bus 003 / Port 010 / Dev 015` に `0cf2:a105 ENE Technology, Inc.` が見える
- 同デバイスの HID インターフェースには `usbhid` が付いている
- 現行パッケージ配下を `rg -i "lian|uni fan|sl v2|0cf2|a105"` で確認したが、
  `liquidctl` 本体コードに Lian Li 用ドライバ実装は見当たらなかった

### 現時点の結論
- いまの Ubuntu 同梱 `liquidctl 1.13.0-2` は、この Lian Li UNI FAN SL V2
  コントローラ (`0cf2:a105`) を扱える版ではない可能性が高い
- 失敗要因は「権限不足」より「対応ドライバ不在」が本命
- `v0.0.0-unknown` は Ubuntu パッケージのメタデータ不整合による表示崩れで、
  それ自体が主因ではないが、導入品質がやや不自然なのは確か

### 上流情報
- 公式 README の Supported devices では
  `Lian Li Uni SL, SL v2, AL, AL v2, SL-Infinity` の最小推奨版が `git` になっている
- つまり、少なくとも確認時点では Ubuntu パッケージ版ではなく、
  公式 Git スナップショット系が必要
- 参照:
  - https://github.com/liquidctl/liquidctl
  - https://github.com/liquidctl/liquidctl/issues/629

### 次の一手
- 既存の apt パッケージは残したまま、隔離した `venv` に公式 Git スナップショットを入れて確認する
- そこで `liquidctl list --debug` / `initialize all` / `status` を再試行する
- 認識できたら、常用方法を
  - `venv` 版を使い続ける
  - 既存 `apt` 版を置き換える
  のどちらかに絞る

### インストール前確認が必要
- 以降はインストール作業を伴う
- 予定している最小手順は概ね以下
```bash
python3 -m venv .venv-liquidctl
. .venv-liquidctl/bin/activate
python -m pip install --upgrade pip
python -m pip install git+https://github.com/liquidctl/liquidctl#egg=liquidctl
python -m liquidctl list --debug
```
