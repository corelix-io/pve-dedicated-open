#!/usr/bin/env bash
# Generation tests for answer.toml and the first-boot script
# Single-quoted needles are literal on purpose.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${SCRIPT_DIR}/lib/logging.sh"
LOG_LEVEL=4
LOG_QUIET=true
source "${SCRIPT_DIR}/lib/ui.sh"
source "${SCRIPT_DIR}/lib/network.sh"
source "${SCRIPT_DIR}/lib/config.sh"
source "${SCRIPT_DIR}/lib/disk.sh"
source "${SCRIPT_DIR}/lib/answer.sh"
source "${SCRIPT_DIR}/lib/firstboot.sh"
source "${SCRIPT_DIR}/lib/providers/common.sh"
source "${SCRIPT_DIR}/lib/providers/hetzner.sh"
source "${SCRIPT_DIR}/lib/providers/ovh.sh"
source "${SCRIPT_DIR}/tests/helpers.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "=== answer.toml / first-boot tests ==="

# --- TOML escaping -----------------------------------------------------------
assert_eq "toml escapes quote and backslash" 'a\"b\\c' "$(answer_toml_escape 'a"b\c')"
assert_eq "toml escapes newline" 'a\nb' "$(answer_toml_escape $'a\nb')"

keys_block="$(answer_render_ssh_keys $'ssh-ed25519 AAAAC3Nz user@a\nssh-rsa AAAAB3Nz my laptop')"
assert_contains "ssh keys rendered whole (not word-split)" '"ssh-ed25519 AAAAC3Nz user@a",' "$keys_block"
assert_contains "comment with spaces kept" '"ssh-rsa AAAAB3Nz my laptop"' "$keys_block"
assert_eq "no keys -> empty block" "" "$(answer_render_ssh_keys "")"

# --- Shared sample state -------------------------------------------------------
PVE_WORKING_DIR="$TMP"
PVE_PROVIDER="hetzner"
PVE_HOSTNAME="pve1"
PVE_FQDN="pve1.example.com"
PVE_TIMEZONE="Europe/Berlin"
PVE_EMAIL="ops@example.com"
PVE_ROOT_PASSWORD='s3cret "pass" \ $x'
PVE_SSH_KEYS=$'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGx user@a\nssh-rsa AAAAB3NzaC1yc2EAAAADAQAB my laptop'
PVE_KEYBOARD="de"
PVE_COUNTRY="de"
PVE_FILESYSTEM="zfs"
PVE_ZFS_RAID="raid1"
PVE_ZFS_COMPRESS="lz4"
PVE_ZFS_ARC_MAX="8192"
PVE_INTERFACE="eth0"
PVE_PREDICTED_IFACE="enp7s0"
PVE_MAIN_IPV4="203.0.113.10"
PVE_MAIN_IPV4_CIDR="203.0.113.10/26"
PVE_MAIN_IPV4_GW="203.0.113.1"
PVE_MAC_ADDRESS="AA:BB:CC:DD:EE:FF"
PVE_IPV6="2a01:4f8:1:2::2"
PVE_IPV6_CIDR="2a01:4f8:1:2::2/64"
PVE_NETWORK_MODE="nat"
PVE_PRIVATE_SUBNET="192.168.26.0/24"
PVE_ENABLE_DHCP=true
PVE_DNS_SERVERS="185.12.64.1 2a01:4ff:ff00::add:1"
PVE_DEBIAN_SUITE="trixie"
SELECTED_DISKS=(nvme0n1 nvme1n1)
config_derive_values >/dev/null

# --- first-boot script ---------------------------------------------------------
firstboot_generate >/dev/null
fb="$TMP/generated/first-boot.sh"
fb_text="$(cat "$fb")"
assert_pass "first-boot script exists" test -f "$fb"
assert_pass "first-boot script parses (bash -n)" bash -n "$fb"
if command -v shellcheck >/dev/null 2>&1; then
    assert_pass "first-boot script passes shellcheck" shellcheck "$fb"
fi
assert_eq "first-boot script is owner-only" "700" "$(stat -c %a "$fb")"
assert_contains "WAN resolved by MAC at runtime" "FB_WAN_MAC=aa:bb:cc:dd:ee:ff" "$fb_text"
assert_contains "interfaces use the placeholder" "bridge-ports __PVE_WAN_IFACE__" "$fb_text"
assert_contains "placeholder substituted at runtime" 's/${FB_WAN_PLACEHOLDER}/${WAN_IFACE}/g' "$fb_text"
assert_contains "WAN name pinned via .link" "10-pve-dedicated-wan.link" "$fb_text"
assert_not_contains "no generation-time timestamps" "$(date +%Y)-" "$fb_text"
assert_contains "trixie uses deb822 proxmox.sources" "/etc/apt/sources.list.d/proxmox.sources" "$fb_text"
assert_contains "ceph tentacle for trixie" "FB_CEPH_RELEASE=ceph-tentacle" "$fb_text"
assert_contains "dnsmasq never serves DNS" "port=0" "$fb_text"
assert_contains "dhcp range from subnet" "dhcp-range=192.168.26.100,192.168.26.200,255.255.255.0,12h" "$fb_text"
assert_contains "dhcp DNS skips IPv6 servers" "dhcp-option=option:dns-server,185.12.64.1"$'\n' "$fb_text"
assert_contains "resolv.conf has search domain" "search example.com" "$fb_text"
assert_contains "sshd config validated before restart" "sshd -t" "$fb_text"
assert_contains "ssh keys kept one per line" $'AAAAIGx user@a\nssh-rsa AAAAB3NzaC1yc2EAAAADAQAB my laptop' "$fb_text"
assert_contains "conntrack module loaded before sysctl" "nf_conntrack" "$fb_text"
assert_contains "ARC max from override (8 GiB)" "FB_ARC_MAX=8589934592" "$fb_text"
assert_contains "nag removal via dpkg hook" "DPkg::Post-Invoke" "$fb_text"
assert_contains "pve-nonag embedded verbatim" "$(cat "${SCRIPT_DIR}/contrib/nonag/pve-nonag")" "$fb_text"
assert_contains "pve-nonag written to sbin" "cat > /usr/local/sbin/pve-nonag <<'PVE_NONAG_EOF'" "$fb_text"
assert_contains "pve-nonag installed with --replace" "/usr/local/sbin/pve-nonag install --replace --quiet" "$fb_text"
assert_not_contains "legacy nag script not written" "cat > /usr/local/sbin/pve-dedicated-nonag" "$fb_text"
assert_not_contains "no inline nag sed" "sed -Ezi" "$fb_text"
assert_not_contains "no cron.daily nag job" "> /etc/cron.daily" "$fb_text"

assert_contains "99mmdebstrap removed" "rm -f /etc/apt/apt.conf.d/99mmdebstrap" "$fb_text"
assert_contains "pve-dedicated apt config written" "/etc/apt/apt.conf.d/99-pve-dedicated-apt" "$fb_text"
assert_contains "translations still skipped" 'Acquire::Languages "none";' "$fb_text"
assert_not_contains "Release expiry check never disabled" "Check-Valid-Until" "$fb_text"
assert_contains "molly-guard installed by default" "fb_apt molly-guard" "$fb_text"
mg_line="$(grep -n 'fb_apt molly-guard' "$fb" | cut -d: -f1)"
apt_line="$(grep -n 'APT sources configured' "$fb" | head -n1 | cut -d: -f1)"
assert_pass "molly-guard installed after the APT sources" test "${mg_line:-0}" -gt "${apt_line:-999999}"

assert_contains "nat: IPv6 forwarding on" "net.ipv6.conf.all.forwarding=1" "$fb_text"
assert_contains "VLAN name limit fallback present" 'wan_sed="s/${FB_WAN_PLACEHOLDER}\.${vid}\b/vlan${vid}/g;${wan_sed}"' "$fb_text"
assert_contains "VLAN name limit is 15" '-gt 15 ]' "$fb_text"

# --- IPv6 forwarding per mode / override ---------------------------------------
assert_eq "ipv6 fwd: nat auto" "1" "$(firstboot_ipv6_forwarding nat auto)"
assert_eq "ipv6 fwd: routed auto" "1" "$(firstboot_ipv6_forwarding routed auto)"
assert_eq "ipv6 fwd: bridged auto" "0" "$(firstboot_ipv6_forwarding bridged auto)"
assert_eq "ipv6 fwd: bridged true" "1" "$(firstboot_ipv6_forwarding bridged true)"
assert_eq "ipv6 fwd: nat false" "0" "$(firstboot_ipv6_forwarding nat false)"
assert_eq "ipv6 fwd: empty setting is auto" "0" "$(firstboot_ipv6_forwarding bridged "")"
fb_sysctl() {
    PVE_NETWORK_MODE="$1" PVE_IPV6_FORWARDING="$2"
    firstboot_generate >/dev/null
    grep -o 'net.ipv6.conf.all.forwarding=[01]' "$fb"
}
assert_eq "first boot: routed auto" "net.ipv6.conf.all.forwarding=1" "$(fb_sysctl routed auto)"
assert_eq "first boot: bridged auto" "net.ipv6.conf.all.forwarding=0" "$(fb_sysctl bridged auto)"
assert_eq "first boot: bridged true" "net.ipv6.conf.all.forwarding=1" "$(fb_sysctl bridged true)"
assert_eq "first boot: nat false" "net.ipv6.conf.all.forwarding=0" "$(fb_sysctl nat false)"
assert_contains "first boot: ip_forward untouched" "net.ipv4.ip_forward=1" "$(cat "$fb")"
source "${SCRIPT_DIR}/lib/ssh-config.sh"
PVE_NETWORK_MODE="bridged" PVE_IPV6_FORWARDING="auto"
sshcfg_generate_templates >/dev/null
assert_eq "legacy sysctl: bridged auto" $'net.ipv4.ip_forward=1\nnet.ipv6.conf.all.forwarding=0' "$(cat "$TMP/generated/90-pve-dedicated.conf")"
PVE_NETWORK_MODE="nat"
sshcfg_generate_templates >/dev/null
assert_contains "legacy sysctl: nat auto" "net.ipv6.conf.all.forwarding=1" "$(cat "$TMP/generated/90-pve-dedicated.conf")"

# --- Hetzner vSwitch nic-vlan in the first-boot script ---------------------------
PVE_NETWORK_MODE="bridged"
PVE_HETZNER_VSWITCH_VLAN="4009" PVE_HETZNER_VSWITCH_IP="10.99.99.11/24"
PVE_HETZNER_VSWITCH_ROUTES="10.0.0.0/16" PVE_HETZNER_VSWITCH_STYLE="nic-vlan"
firstboot_generate >/dev/null
fb_text="$(cat "$fb")"
assert_pass "nic-vlan first-boot script parses (bash -n)" bash -n "$fb"
if command -v shellcheck >/dev/null 2>&1; then
    assert_pass "nic-vlan first-boot script passes shellcheck" shellcheck "$fb"
fi
assert_contains "nic-vlan template uses <placeholder>.<vid>" "iface __PVE_WAN_IFACE__.4009 inet static" "$fb_text"
assert_contains "nic-vlan route dev in template" "dev __PVE_WAN_IFACE__.4009" "$fb_text"
PVE_HETZNER_VSWITCH_VLAN="" PVE_HETZNER_VSWITCH_IP="" PVE_HETZNER_VSWITCH_ROUTES=""
PVE_HETZNER_VSWITCH_STYLE="bridge-vlan" PVE_NETWORK_MODE="nat" PVE_IPV6_FORWARDING="auto"

PVE_DEBIAN_SUITE="bookworm"
firstboot_generate >/dev/null
assert_contains "bookworm keeps .list + ceph-squid" "FB_CEPH_RELEASE=ceph-squid" "$(cat "$fb")"
PVE_DEBIAN_SUITE="trixie"

# --- Ceph repository choice ----------------------------------------------------
assert_eq "ceph helper: trixie default" "ceph-tentacle" "$(firstboot_ceph_release trixie "")"
assert_eq "ceph helper: trixie tentacle" "ceph-tentacle" "$(firstboot_ceph_release trixie tentacle)"
assert_eq "ceph helper: trixie squid" "ceph-squid" "$(firstboot_ceph_release trixie squid)"
assert_eq "ceph helper: trixie none" "" "$(firstboot_ceph_release trixie none)"
assert_eq "ceph helper: bookworm default" "ceph-squid" "$(firstboot_ceph_release bookworm "")"
assert_eq "ceph helper: bookworm squid" "ceph-squid" "$(firstboot_ceph_release bookworm squid)"
assert_eq "ceph helper: bookworm none" "" "$(firstboot_ceph_release bookworm none)"
assert_fail "ceph helper: bookworm tentacle refused" firstboot_ceph_release bookworm tentacle
assert_fail "ceph helper: unknown value refused" firstboot_ceph_release trixie reef
assert_pass "ceph helper: none succeeds" firstboot_ceph_release trixie none

# Invoked through assert_fail.
# shellcheck disable=SC2329
fb_generate_isolated() { ( firstboot_generate ); }

# suite repo -> FB_CEPH_RELEASE in the generated script ('' = none: no
# variable, no repository file)
while read -r suite repo want; do
    [[ "$repo" == "-" ]] && repo=""
    PVE_DEBIAN_SUITE="$suite"
    PVE_CEPH_REPO="$repo"
    firstboot_generate >/dev/null
    gen="$(cat "$fb")"
    if [[ "$want" == "''" ]]; then
        assert_not_contains "first boot ${suite}/none: no FB_CEPH_RELEASE" "FB_CEPH_RELEASE" "$gen"
        assert_not_contains "first boot ${suite}/none: no ceph.sources" "ceph.sources <<" "$gen"
        assert_not_contains "first boot ${suite}/none: no ceph .list" "ceph-no-subscription.list" "$gen"
        assert_contains "first boot ${suite}/none: log says no Ceph repo" "no Ceph repository" "$gen"
    else
        assert_contains "first boot ${suite}/${repo:-default}: FB_CEPH_RELEASE=${want}" \
            "FB_CEPH_RELEASE=${want}"$'\n' "$gen"
        assert_contains "first boot ${suite}/${repo:-default}: ceph repo written" "debian/\${FB_CEPH_RELEASE}" "$gen"
    fi
    assert_pass "first boot ${suite}/${repo:-default}: bash -n" bash -n "$fb"
done <<'MATRIX'
trixie - ceph-tentacle
trixie tentacle ceph-tentacle
trixie squid ceph-squid
trixie none ''
bookworm - ceph-squid
bookworm squid ceph-squid
bookworm none ''
MATRIX
PVE_DEBIAN_SUITE="trixie"
if command -v shellcheck >/dev/null 2>&1; then
    PVE_CEPH_REPO="none"
    firstboot_generate >/dev/null
    assert_pass "first boot without Ceph repo passes shellcheck" shellcheck "$fb"
fi
PVE_DEBIAN_SUITE="bookworm"
PVE_CEPH_REPO="tentacle"
assert_fail "first boot: tentacle on bookworm refused" fb_generate_isolated
PVE_DEBIAN_SUITE="trixie"
PVE_CEPH_REPO="bogus"
assert_fail "first boot: unknown Ceph repo refused" fb_generate_isolated
PVE_CEPH_REPO=""

# --- molly-guard opt-out -------------------------------------------------------
PVE_MOLLY_GUARD=false
firstboot_generate >/dev/null
assert_not_contains "molly-guard absent when disabled" "molly-guard" "$(cat "$fb")"
PVE_MOLLY_GUARD=true

# --- SSH fallback path (remote commands captured, not run) ---------------------
source "${SCRIPT_DIR}/lib/ssh-config.sh"
SSH_LOG="$TMP/ssh-commands"
# Stubs replace the real SSH transport and spinner for this suite.
# shellcheck disable=SC2317,SC2329
_sshcfg_ssh() { printf '%s\n' "$*" >> "$SSH_LOG"; }
# shellcheck disable=SC2317,SC2329
ui_spinner_start() { :; }
# shellcheck disable=SC2317,SC2329
ui_spinner_stop() { :; }
QEMU_PID=""
: > "$SSH_LOG"
sshcfg_run_commands >/dev/null 2>&1
sshcfg_shutdown >/dev/null 2>&1
ssh_text="$(cat "$SSH_LOG")"
assert_contains "ssh path: 99mmdebstrap removed" "rm -f /etc/apt/apt.conf.d/99mmdebstrap" "$ssh_text"
assert_contains "ssh path: translations skipped" 'Acquire::Languages "none";' "$ssh_text"
assert_not_contains "ssh path: Release expiry check never disabled" "Check-Valid-Until" "$ssh_text"
assert_contains "ssh path: default ceph repo for trixie" "debian/ceph-tentacle trixie" "$ssh_text"
assert_contains "ssh path: molly-guard installed" "Acquire::ForceIPv4=true install -yq molly-guard" "$ssh_text"
assert_contains "ssh path: apt update forces IPv4" "Acquire::ForceIPv4=true update" "$ssh_text"
assert_contains "ssh path: VM stopped with systemctl poweroff" "systemctl poweroff" "$ssh_text"
assert_not_contains "ssh path: no bare poweroff" $'\npoweroff' $'\n'"$ssh_text"
: > "$SSH_LOG"
PVE_CEPH_REPO="none" PVE_MOLLY_GUARD=false
sshcfg_run_commands >/dev/null 2>&1
ssh_text="$(cat "$SSH_LOG")"
assert_not_contains "ssh path: none writes no ceph repo" "ceph-no-subscription" "$ssh_text"
assert_contains "ssh path: PVE repo still written" "pve-no-subscription" "$ssh_text"
assert_not_contains "ssh path: molly-guard skipped when disabled" "molly-guard" "$ssh_text"
PVE_CEPH_REPO="" PVE_MOLLY_GUARD=true

# --- answer.toml -------------------------------------------------------------
firstboot_generate >/dev/null
answer_generate >/dev/null
ans="$TMP/generated/answer.toml"
ans_text="$(cat "$ans")"
assert_eq "answer.toml is owner-only" "600" "$(stat -c %a "$ans")"
if command -v openssl >/dev/null 2>&1; then
    assert_contains "root password stored hashed" 'root-password-hashed = "$6$' "$ans_text"
    assert_not_contains "plaintext password absent" 's3cret' "$ans_text"
fi
assert_contains "fqdn set" 'fqdn = "pve1.example.com"' "$ans_text"
assert_contains "disk list uses virtio names" 'disk-list = ["vda","vdb"]' "$ans_text"
assert_contains "zfs arc-max numeric" 'zfs.arc-max = 8192' "$ans_text"
assert_contains "first-boot section present" 'ordering = "fully-up"' "$ans_text"
assert_contains "whole ssh key entries" '"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGx user@a",' "$ans_text"
if command -v python3 >/dev/null 2>&1 && python3 -c 'import tomllib' 2>/dev/null; then
    assert_pass "answer.toml is valid TOML" python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$ans"
    PVE_ROOT_PASSWORD_SAVED="$PVE_ROOT_PASSWORD"
    answer_hash_password() { return 1; }
    answer_generate >/dev/null 2>&1
    assert_pass "plaintext fallback stays valid TOML with quotes/backslashes" \
        python3 -c 'import sys, tomllib; d = tomllib.load(open(sys.argv[1], "rb")); assert d["global"]["root-password"] == sys.argv[2]' "$ans" "$PVE_ROOT_PASSWORD_SAVED"
fi

# --- ZFS ARC limits ----------------------------------------------------------
GIB=1073741824
assert_eq "64 GiB host default" "$(( 65536 * 1048576 * 5 / 100 )) $(( 65536 * 1048576 * 15 / 100 ))" "$(firstboot_zfs_arc_limits 65536 "")"
assert_eq "small override clamps min to half" "$(( 256 * 1048576 )) $(( 512 * 1048576 ))" "$(firstboot_zfs_arc_limits 131072 512)"
assert_eq "tiny host floors" "${GIB} $(( 2 * GIB ))" "$(firstboot_zfs_arc_limits 4096 "")"

tests_summary
