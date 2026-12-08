#!/usr/bin/env bash
# pve-nonag (contrib/nonag) against real proxmoxlib.js excerpts, with stub
# systemctl / dpkg-query / logger / apt-get on PATH that record their calls.
# Single-quoted stub bodies expand when the stubs run.
# shellcheck disable=SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${SCRIPT_DIR}/tests/helpers.sh"

NONAG="${SCRIPT_DIR}/contrib/nonag/pve-nonag"
FIX="${SCRIPT_DIR}/tests/fixtures/nonag"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

E="${TMP}/env"
JS="${E}/js/proxmoxlib.js"
STATE="${E}/state"
ROOT="${E}/root"
APT_D="${ROOT}/etc/apt/apt.conf.d"

# Fresh sandbox with FIXTURE as proxmoxlib.js and VERSION as the toolkit.
setup() {
    local fixture="$1" version="$2"
    rm -rf "$E"
    mkdir -p "${E}/bin" "${E}/js" "$ROOT"
    cp "${FIX}/${fixture}" "$JS"
    chmod 0644 "$JS"
    printf '%s' "$version" > "${E}/version"
    : > "${E}/systemctl.calls"
    : > "${E}/logger.calls"
    : > "${E}/apt-get.calls"
    local tool
    for tool in systemctl logger apt-get; do
        printf '#!/bin/sh\necho "$*" >> "${NONAG_TEST_ENV}/%s.calls"\n' "$tool" > "${E}/bin/${tool}"
    done
    printf '#!/bin/sh\ncat "${NONAG_TEST_ENV}/version"\n' > "${E}/bin/dpkg-query"
    chmod 0755 "${E}/bin/"*
}

set_version() { printf '%s' "$1" > "${E}/version"; }

nonag() {
    PATH="${E}/bin:${PATH}" NONAG_TEST_ENV="$E" \
        PVE_NONAG_ROOT="$ROOT" PVE_NONAG_LIB="$JS" PVE_NONAG_STATE_DIR="$STATE" \
        bash "$NONAG" "$@"
}

nonag_rc() {
    local rc=0
    nonag "$@" >/dev/null 2>&1 || rc=$?
    echo "$rc"
}

restarts() { grep -c '^try-restart pveproxy.service$' "${E}/systemctl.calls"; }
log_lines() { wc -l < "${E}/logger.calls" | tr -d ' '; }
sum() { sha256sum "$1" | cut -d' ' -f1; }
changed_lines() { diff "$1" "$2" | grep -c '^[<>]'; }

echo "=== pve-nonag tests ==="

assert_pass "script parses (bash -n)" bash -n "$NONAG"
assert_eq "script is executable in git" "755" "$(stat -c %a "$NONAG")"
assert_eq "help exits 0" "0" "$(nonag_rc help)"
assert_eq "unknown command exits 64" "64" "$(nonag_rc frobnicate)"

# --- Real excerpts: PVE 8 (4.x) and PVE 9 (5.x) ------------------------------
for fx in "proxmoxlib-4.3.9.js:4.3.9" "proxmoxlib-5.2.9.js:5.2.9"; do
    fixture="${fx%%:*}"
    ver="${fx##*:}"
    echo "--- ${fixture} ---"
    setup "$fixture" "$ver"

    assert_eq "${ver}: status 1 before" "1" "$(nonag_rc status)"
    assert_contains "${ver}: status prints toolkit version" "proxmox-widget-toolkit ${ver}" "$(nonag status 2>&1)"

    out="$(nonag apply 2>&1)"
    assert_eq "${ver}: apply prints nothing" "" "$out"
    assert_eq "${ver}: first apply restarts pveproxy once" "1" "$(restarts)"
    assert_pass "${ver}: marker present" grep -qF 'void({ //Ext.Msg.show({' "$JS"
    assert_eq "${ver}: only the dialog line changed" "2" "$(changed_lines "${FIX}/${fixture}" "$JS")"
    assert_eq "${ver}: file mode kept" "644" "$(stat -c %a "$JS")"
    assert_pass "${ver}: pristine backup written" cmp -s "${FIX}/${fixture}" "${STATE}/proxmoxlib.js.orig-${ver}"
    assert_eq "${ver}: one journal line" "1" "$(log_lines)"
    assert_eq "${ver}: status 0 after" "0" "$(nonag_rc status)"
    assert_eq "${ver}: no temp files left" "1" "$(find "${E}/js" -type f | wc -l | tr -d ' ')"

    before="$(sum "$JS")"
    backup_before="$(sum "${STATE}/proxmoxlib.js.orig-${ver}")"
    nonag apply >/dev/null 2>&1
    nonag apply >/dev/null 2>&1
    assert_eq "${ver}: repeated apply -> no restart" "1" "$(restarts)"
    assert_eq "${ver}: repeated apply -> file unchanged" "$before" "$(sum "$JS")"
    assert_eq "${ver}: repeated apply -> silent journal" "1" "$(log_lines)"

    # Simulated reinstall of the same version: dpkg writes the pristine file.
    cp "${FIX}/${fixture}" "$JS"
    nonag apply >/dev/null 2>&1
    assert_eq "${ver}: reinstall -> exactly one more restart" "2" "$(restarts)"
    assert_eq "${ver}: reinstall -> patched again" "$before" "$(sum "$JS")"
    assert_eq "${ver}: backup written once" "$backup_before" "$(sum "${STATE}/proxmoxlib.js.orig-${ver}")"
done

# --- Version change: backup rotated, other versions pruned --------------------
setup "proxmoxlib-5.2.9.js" "5.2.9"
nonag apply >/dev/null 2>&1
set_version "5.2.10"
nonag apply >/dev/null 2>&1
assert_eq "patched file + new version -> no restart" "1" "$(restarts)"
assert_fail "no backup taken from a patched file" test -e "${STATE}/proxmoxlib.js.orig-5.2.10"
cp "${FIX}/proxmoxlib-5.2.9.js" "$JS"
nonag apply >/dev/null 2>&1
assert_eq "upgrade -> one restart" "2" "$(restarts)"
assert_pass "backup for the new version" test -f "${STATE}/proxmoxlib.js.orig-5.2.10"
assert_fail "backup for the old version pruned" test -e "${STATE}/proxmoxlib.js.orig-5.2.9"

# --- Legacy .bak next to the library is removed --------------------------------
setup "proxmoxlib-4.3.9.js" "4.3.9"
cp "$JS" "${JS}.bak"
nonag apply >/dev/null 2>&1
assert_fail "legacy proxmoxlib.js.bak removed" test -e "${JS}.bak"

# --- Upstream changed the dialog ----------------------------------------------
setup "proxmoxlib-changed.js" "5.3.0"
assert_eq "changed: status 2" "2" "$(nonag_rc status)"
assert_contains "changed: status explains" "pattern not found" "$(nonag status 2>&1)"
out="$(nonag apply 2>&1)"
nonag apply >/dev/null 2>&1
nonag apply >/dev/null 2>&1
assert_eq "changed: apply prints nothing" "" "$out"
assert_eq "changed: apply exits 0" "0" "$(nonag_rc apply)"
assert_eq "changed: no restart across applies" "0" "$(restarts)"
assert_eq "changed: one journal line for the version" "1" "$(log_lines)"
assert_contains "changed: journal names the version" "5.3.0" "$(cat "${E}/logger.calls")"
assert_pass "changed: file untouched" cmp -s "${FIX}/proxmoxlib-changed.js" "$JS"
assert_fail "changed: no backup" test -e "${STATE}/proxmoxlib.js.orig-5.3.0"
set_version "5.3.1"
nonag apply >/dev/null 2>&1
nonag apply >/dev/null 2>&1
assert_eq "changed: one more line for the next version" "2" "$(log_lines)"
assert_eq "changed: still no restart" "0" "$(restarts)"

# --- Missing toolkit ----------------------------------------------------------
setup "proxmoxlib-5.2.9.js" "5.2.9"
rm -f "$JS"
assert_eq "missing lib: apply exits 0" "0" "$(nonag_rc apply)"
assert_eq "missing lib: status 3" "3" "$(nonag_rc status)"
assert_eq "missing lib: install fails" "1" "$(nonag_rc install)"

# --- install: legacy migration and coexistence --------------------------------
setup "proxmoxlib-5.2.9.js" "5.2.9"
mkdir -p "$APT_D" "${ROOT}/etc/cron.daily" "${ROOT}/etc/cron.d" "${ROOT}/usr/local/sbin"
printf '#!/bin/sh\nsed -i s/x/y/ /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js\n' \
    > "${ROOT}/etc/cron.daily/pve-nosub"
echo 'DPkg::Post-Invoke { "/usr/local/sbin/pve-dedicated-nonag || true"; };' \
    > "${APT_D}/99-pve-dedicated-nonag"
printf '#!/bin/sh\nexit 0\n' > "${ROOT}/usr/local/sbin/pve-dedicated-nonag"
echo 'DPkg::Post-Invoke { "dpkg -V proxmox-widget-toolkit | grep -q /proxmoxlib\.js$; ..."; };' \
    > "${APT_D}/no-nag-script"
echo '17 3 * * * root grep -q x /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js' \
    > "${ROOT}/etc/cron.d/custom-nag"
echo 'APT::Install-Recommends "false";' > "${APT_D}/50unrelated"

err="$(nonag install 2>&1 >/dev/null)"
assert_contains "install warns about pve-nosub" "${ROOT}/etc/cron.daily/pve-nosub" "$err"
assert_contains "install warns about no-nag-script" "${APT_D}/no-nag-script" "$err"
assert_contains "install warns about cron.d file" "${ROOT}/etc/cron.d/custom-nag" "$err"
assert_contains "install suggests --replace" "--replace" "$err"
assert_not_contains "unrelated apt file not flagged" "50unrelated" "$err"
assert_pass "without --replace: pve-nosub kept" test -e "${ROOT}/etc/cron.daily/pve-nosub"
assert_fail "legacy hook always removed" test -e "${APT_D}/99-pve-dedicated-nonag"
assert_fail "legacy script always removed" test -e "${ROOT}/usr/local/sbin/pve-dedicated-nonag"
assert_eq "script installed 0755" "755" "$(stat -c %a "${ROOT}/usr/local/sbin/pve-nonag")"
assert_pass "installed script is this script" cmp -s "$NONAG" "${ROOT}/usr/local/sbin/pve-nonag"
hook="$(cat "${APT_D}/99-pve-nonag" 2>/dev/null)"
assert_contains "hook guarded and never fails apt" \
    'DPkg::Post-Invoke { "[ -x /usr/local/sbin/pve-nonag ] && /usr/local/sbin/pve-nonag apply || true"; };' "$hook"
assert_eq "hook mode 0644" "644" "$(stat -c %a "${APT_D}/99-pve-nonag")"
if command -v apt-config >/dev/null 2>&1; then
    assert_contains "apt parses the hook" "pve-nonag apply || true" \
        "$(apt-config -c "${APT_D}/99-pve-nonag" dump 2>&1)"
fi
assert_eq "install patched with one restart" "1" "$(restarts)"
assert_eq "status 0 after install" "0" "$(nonag_rc status)"
assert_not_contains "own hook not reported as other patcher" "99-pve-nonag" \
    "$(nonag status 2>&1 | grep '^other patcher')"

out="$(nonag install --replace --quiet 2>&1)"
assert_eq "install --quiet is silent" "" "$out"
assert_fail "--replace removes pve-nosub" test -e "${ROOT}/etc/cron.daily/pve-nosub"
assert_fail "--replace removes no-nag-script" test -e "${APT_D}/no-nag-script"
assert_fail "--replace removes other proxmoxlib.js cron" test -e "${ROOT}/etc/cron.d/custom-nag"
assert_pass "--replace keeps unrelated apt config" test -e "${APT_D}/50unrelated"
assert_pass "--replace keeps our hook" test -e "${APT_D}/99-pve-nonag"
assert_eq "second install -> no restart" "1" "$(restarts)"

# pve-nag-buster layout
mkdir -p "${ROOT}/usr/share"
echo 'DPkg::Post-Invoke { "/usr/share/pve-nag-buster.sh || true"; };' > "${APT_D}/86pve-nags"
printf '#!/bin/sh\nexit 0\n' > "${ROOT}/usr/share/pve-nag-buster.sh"
assert_contains "status lists pve-nag-buster" "other patcher: ${APT_D}/86pve-nags" "$(nonag status 2>&1)"
nonag install --replace >/dev/null 2>&1
assert_fail "--replace removes 86pve-nags" test -e "${APT_D}/86pve-nags"
assert_fail "--replace removes pve-nag-buster.sh" test -e "${ROOT}/usr/share/pve-nag-buster.sh"

# Installed copy is what the hook runs: it must patch on its own.
cp "${FIX}/proxmoxlib-5.2.9.js" "$JS"
PATH="${E}/bin:${PATH}" NONAG_TEST_ENV="$E" PVE_NONAG_ROOT="$ROOT" \
    PVE_NONAG_LIB="$JS" PVE_NONAG_STATE_DIR="$STATE" \
    "${ROOT}/usr/local/sbin/pve-nonag" apply
assert_eq "installed copy re-patches after reinstall" "0" "$(nonag_rc status)"
assert_eq "installed copy restarted once" "2" "$(restarts)"

# --- uninstall ------------------------------------------------------------------
nonag uninstall >/dev/null 2>&1
assert_pass "uninstall restores the pristine file" cmp -s "${FIX}/proxmoxlib-5.2.9.js" "$JS"
assert_fail "uninstall removes the hook" test -e "${APT_D}/99-pve-nonag"
assert_fail "uninstall removes the script" test -e "${ROOT}/usr/local/sbin/pve-nonag"
assert_fail "uninstall removes the state dir" test -e "$STATE"
assert_eq "uninstall restarts pveproxy" "3" "$(restarts)"
assert_eq "uninstall did not need apt-get" "0" "$(wc -l < "${E}/apt-get.calls" | tr -d ' ')"
assert_eq "status 1 after uninstall" "1" "$(nonag_rc status)"

# Without a backup, uninstall falls back to reinstalling the package.
setup "proxmoxlib-4.3.9.js" "4.3.9"
nonag install --quiet >/dev/null 2>&1
rm -f "${STATE}/proxmoxlib.js.orig-4.3.9"
nonag uninstall >/dev/null 2>&1
assert_contains "no backup -> apt-get reinstall" "install --reinstall -y proxmox-widget-toolkit" \
    "$(cat "${E}/apt-get.calls")"

tests_summary
