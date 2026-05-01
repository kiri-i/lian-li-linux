# atlas/ — Atlas host operational config

This directory holds the operational state for the `Atlas` host (the
machine this checkout lives on). It is **not** part of upstream
`sgtaziz/lian-li-linux` — it lives only on the private mirror.

## Layout

```
atlas/
├── docs/        Plans, decisions, design notes for this host.
├── scripts/     Install / monitor / probe scripts. Run from anywhere.
├── configs/     Snapshots of installed config files
│                (~/.config/lianli/config.json, CC overrides, etc.)
└── udev/        udev rules to drop into /etc/udev/rules.d/
```

## Live install paths (Atlas)

| Source under atlas/                          | Installed path                                    |
|----------------------------------------------|---------------------------------------------------|
| `udev/98-lianli-tllcd.rules`                 | `/etc/udev/rules.d/98-lianli-tllcd.rules`         |
| `udev/71-liquidctl.rules`                    | `/etc/udev/rules.d/71-liquidctl.rules`            |
| `configs/lianli-config.json`                 | `~/.config/lianli/config.json`                    |
| `configs/coolercontrold-override.conf`       | `/etc/systemd/system/coolercontrold.service.d/override.conf` |
| `scripts/sensor-pressure.sh`                 | (referenced in lianli config by absolute path)    |

The patched `lianli-daemon` binary is installed at `/usr/bin/lianli-daemon`
via `scripts/install-patched-daemon.sh`. The systemd user unit lives at
`/usr/lib/systemd/user/lianli-daemon.service` (managed by the upstream's
own install steps, not this directory).

## Workflow notes

- **Daily development**: work on `work/main` of this private mirror.
- **PR submission**: cherry-pick the relevant `crates/` commits to the
  public fork (`kiri-i/lian-li-linux`) on a `pr/<topic>` branch. Do NOT
  push `atlas/` upstream.
- **Upstream sync**: `git fetch upstream && git merge --ff-only upstream/main`
  on `main`, then rebase `work/main` on top.
