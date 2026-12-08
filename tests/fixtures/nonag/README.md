# pve-nonag fixtures

Excerpts of `/usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js`
(the `checked_command` function with the subscription dialog), cut verbatim
from the official packages on `download.proxmox.com` (pve-no-subscription,
binary-amd64). Only the excerpt is kept in the repo.

| File | Package | Suite | Lines of proxmoxlib.js | .deb SHA256 |
|------|---------|-------|------------------------|-------------|
| `proxmoxlib-4.3.9.js` | `proxmox-widget-toolkit_4.3.9_all.deb` (PVE 8) | bookworm | 548-585 | `0b74ecd10816d58f449a7f1fa51de49826d5bd6cbbf76782d2a5b16516375b25` |
| `proxmoxlib-5.2.9.js` | `proxmox-widget-toolkit_5.2.9_all.deb` (PVE 9) | trixie | 604-646 | `415458d8c2219f1aeecc33d20d53fc3103bda803f412091a56499087e8a43220` |
| `proxmoxlib-changed.js` | synthetic: `proxmoxlib-5.2.9.js` with `Ext.Msg.show({` replaced by `Proxmox.Utils.showSubscriptionNotice({` | -- | -- | -- |

The "changed" fixture still contains `No valid subscription` but no longer
matches the patch pattern; it simulates an upstream change of the dialog.

To refresh: read `dists/<suite>/pve-no-subscription/binary-amd64/Packages.gz`,
download the latest `proxmox-widget-toolkit` `.deb`, check its SHA256,
`dpkg-deb -x` it into an empty directory and copy the lines around
`No valid sub`.

Add a row to the table above and the new file to the per-fixture loop
(`for fx in "proxmoxlib-4.3.9.js:4.3.9" ...`) in `tests/test-nonag.sh`.
