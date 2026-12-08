# pve-nonag

Hides the "No valid subscription" dialog of the Proxmox VE web UI and
keeps it hidden across `proxmox-widget-toolkit` upgrades.

`pve-nonag` is a single Bash script with no dependency on the rest of
pve-dedicated. It runs on any Proxmox VE 8 (bookworm, toolkit 4.x) or
Proxmox VE 9 (trixie, toolkit 5.x) node. pve-dedicated installs it at
first boot; this directory is the canonical copy.

## Install

From a checked-out release tag or an extracted release bundle:

```bash
install -m 0755 contrib/nonag/pve-nonag /usr/local/sbin/ && pve-nonag install --replace
```

`install` (as root):

1. copies itself to `/usr/local/sbin/pve-nonag` when run from elsewhere;
2. removes the pve-dedicated 3.0/3.1 helper
   (`/usr/local/sbin/pve-dedicated-nonag`,
   `/etc/apt/apt.conf.d/99-pve-dedicated-nonag`), always;
3. lists other nag patchers and, with `--replace`, removes them
   (see [Coexistence](#coexistence));
4. writes the dpkg hook `/etc/apt/apt.conf.d/99-pve-nonag`:

   ```
   DPkg::Post-Invoke { "[ -x /usr/local/sbin/pve-nonag ] && /usr/local/sbin/pve-nonag apply || true"; };
   ```

   The `[ -x ]` guard and `|| true` keep apt working if the script is
   deleted by hand or fails;
5. runs `apply` once.

`--quiet` prints warnings only (used by the installer).

## Commands

| Command | Purpose |
|---------|---------|
| `install [--replace] [--quiet]` | Install the script and the hook, then patch. |
| `apply` | Patch if needed. Entry point of the dpkg hook. |
| `status` | Print the toolkit version and the patch state. |
| `uninstall` | Remove hook, script and state; restore the pristine file. |
| `help` | Usage. |

### `apply`

Runs after every dpkg operation, so it is silent on stdout and logs to the
journal only (`journalctl -t pve-nonag`):

- already patched (marker `void({ //Ext.Msg.show`): exit 0, nothing logged;
- the dialog pattern is not in the file (upstream changed it): one journal
  line per toolkit version (state file
  `/var/lib/pve-nonag/unpatchable-<version>`), exit 0, no restart;
- otherwise: keep a pristine copy
  `/var/lib/pve-nonag/proxmoxlib.js.orig-<version>` (only if absent and
  only from an unpatched file; copies of other versions are pruned), write
  the patched file to a temp file in the same directory, compare checksums,
  `mv` it into place and `systemctl try-restart pveproxy.service` once.

The `proxmoxlib.js.bak` that the old `sed -i.bak` patchers left next to the
library is deleted.

The patch is the long-standing community one: the `Ext.Msg.show({ title:
gettext('No valid sub...` call becomes `void({ //Ext.Msg.show(...`, so the
dialog is never shown and the original action runs.

### `status`

```
$ pve-nonag status
proxmox-widget-toolkit 5.2.9
state: patched (subscription dialog hidden)
hook: /etc/apt/apt.conf.d/99-pve-nonag
backup: /var/lib/pve-nonag/proxmoxlib.js.orig-5.2.9
```

| Exit code | Meaning |
|-----------|---------|
| 0 | patched |
| 1 | patchable (not patched yet; run `pve-nonag apply`) |
| 2 | pattern not found (toolkit changed; pve-nonag needs an update) |
| 3 | `proxmoxlib.js` missing (not a Proxmox VE node) |

Other nag patchers found on the node are listed as `other patcher: <path>`.

## Coexistence

Two patchers editing the same file fight each other on every upgrade.
`install` looks for:

- `/etc/cron.daily/pve-nosub`
- pve-nag-buster: `/etc/apt/apt.conf.d/86pve-nags`,
  `/usr/share/pve-nag-buster.sh`
- the community post-install `no-nag-script`
  (`/etc/apt/apt.conf.d/no-nag-script`)
- any other file in `/etc/apt/apt.conf.d/` or `/etc/cron.{hourly,daily,weekly,monthly,d}/`
  that mentions `proxmoxlib.js` (except `99-pve-nonag`)

Without `--replace` they are listed as warnings and left alone. With
`--replace` they are deleted. If another patcher already modified the file
in a different way, reinstall the toolkit so pve-nonag starts from the
pristine file: `apt-get install --reinstall proxmox-widget-toolkit` (the
hook patches it again).

## Uninstall

```bash
pve-nonag uninstall
```

Removes the hook (and the 3.x legacy files), restores `proxmoxlib.js` from
`/var/lib/pve-nonag/proxmoxlib.js.orig-<installed version>` when present,
otherwise runs `apt-get install --reinstall proxmox-widget-toolkit`,
restarts pveproxy, then deletes `/var/lib/pve-nonag/` and the script.

## Testing

`tests/test-nonag.sh` runs the script against real excerpts of
`proxmoxlib.js` (`tests/fixtures/nonag/`) with stub `systemctl`,
`dpkg-query` and `logger`. The paths can be redirected with
`PVE_NONAG_LIB`, `PVE_NONAG_STATE_DIR`, `PVE_NONAG_APT_DIR` and
`PVE_NONAG_ROOT` (prefix for `/etc` and `/usr/local/sbin`; when set, the
root check is skipped). These variables are for tests only.

---

Provided freely by Corelix.io - Made in France. Author: Amir Moradi.
BSD 3-Clause License with Branding Protection (see `LICENSE`).
