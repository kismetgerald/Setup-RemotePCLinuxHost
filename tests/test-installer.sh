#!/usr/bin/env bash
#
# Integration tests for setup-remotepc-linuxhost.sh. They run the installer
# for real, as root, against a stand-in remotepc-host.service (sleep) and a
# stock Ubuntu /etc/gdm3/custom.conf, then check the files, the units, the
# watchdog's restarts, a second, no-change run, and --uninstall.
#
# These tests change the system, so they run only in CI (CI=true) or on a
# throwaway VM when given --i-understand-this-changes-the-system. They refuse
# to run where /opt/remotepc-host or /etc/gdm3/custom.conf already exists.
#
# Usage:  sudo --preserve-env=CI bash tests/test-installer.sh
#
# Exits 1 if any test fails, 2 if the tests can't run here.

set -u

cd "$(dirname "$0")/.." || exit 1
INSTALLER=./setup-remotepc-linuxhost.sh
GDM_CONF=/etc/gdm3/custom.conf
HOST_UNIT_FILE=/etc/systemd/system/remotepc-host.service
STRIKE=/run/remotepc-watchdog.strike
WATCHDOG=/usr/local/sbin/remotepc-watchdog.sh
WD_SERVICE=/etc/systemd/system/remotepc-watchdog.service
WD_TIMER=/etc/systemd/system/remotepc-watchdog.timer
DROPIN=/etc/systemd/system/remotepc-host.service.d/10-wait-for-dns.conf
FAKE_UPTIME=/run/test-remotepc-watchdog-uptime
TEST_DROPIN_DIR=/etc/systemd/system/remotepc-watchdog.service.d
failures=0

refuse() { echo "test-installer.sh: $*" >&2; exit 2; }

if [ "${CI:-}" != true ] && [ "${1:-}" != --i-understand-this-changes-the-system ]; then
    refuse "this test edits $GDM_CONF and installs systemd units; run it in CI or on a throwaway VM with --i-understand-this-changes-the-system"
fi
[ "$(id -u)" -eq 0 ] || refuse "run as root"
[ -d /run/systemd/system ] || refuse "systemd is not running"
[ ! -e /opt/remotepc-host ] || refuse "a real RemotePC host is installed here"
[ ! -e "$GDM_CONF" ] || refuse "$GDM_CONF already exists"

check() {   # check NAME COMMAND...: pass if COMMAND succeeds
    local name=$1
    shift
    if "$@"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name"
        failures=$((failures + 1))
    fi
}

# run_installer [ARGS...]: sets OUT (stdout and stderr) and RC.
run_installer() {
    OUT=$(bash "$INSTALLER" "$@" 2>&1)
    RC=$?
    printf '%s\n' "$OUT" | sed 's/^/     | /'
}

out_has()  { printf '%s' "$OUT" | grep -qF -- "$1"; }
rc_is()    { [ "$RC" -eq "$1" ]; }
invocation() { systemctl show -p InvocationID --value remotepc-host.service; }
dropin_loaded() { systemctl show -p DropInPaths --value remotepc-host.service | grep -q 10-wait-for-dns.conf; }
status_none()   { ! /usr/local/sbin/remotepc-watchdog.sh --status; }
restart_logged() { journalctl -t remotepc-watchdog.sh --no-pager | grep -q "two checks in a row"; }
dns_wait_ran()  { systemctl show -p ExecStartPre --value remotepc-host.service | grep -q "status=0"; }
host_stopped()  { ! systemctl is-active --quiet remotepc-host.service; }
no_reboot_msg() { ! printf '%s' "$OUT" | grep -qE "Reboot needed|Rebooting"; }
dropin_gone()   { ! dropin_loaded; }
timer_gone()    { ! systemctl cat remotepc-watchdog.timer >/dev/null 2>&1; }
files_gone()    { [ ! -e "$WATCHDOG" ] && [ ! -e "$WD_SERVICE" ] && [ ! -e "$WD_TIMER" ] && [ ! -e "$DROPIN" ]; }
wayland_on()    { grep -q '^#WaylandEnable=false$' "$GDM_CONF" && ! grep -qE '^[[:space:]]*WaylandEnable' "$GDM_CONF"; }
early_logged()  { journalctl -t remotepc-watchdog.sh --no-pager | grep -q "130s after boot - restarting"; }

# Wait until the watchdog service is not running (it is a oneshot).
wait_watchdog() {
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        case $(systemctl show -p ActiveState --value remotepc-watchdog.service) in
            activating|deactivating) sleep 1 ;;
            *) return 0 ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Stand-ins: Ubuntu 24.04's stock custom.conf and a RemotePC host that never
# connects to anything.
# ---------------------------------------------------------------------------

mkdir -p /etc/gdm3
cat > "$GDM_CONF" <<'EOF'
# GDM configuration storage
#
# See /usr/share/gdm/gdm.schemas for a list of available options.

[daemon]
# Uncomment the line below to force the login screen to use Xorg
#WaylandEnable=false

# Enabling automatic login

# Enabling timed login
#  TimedLoginEnable = true
#  TimedLogin = user1
#  TimedLoginDelay = 10

[security]

[xdmcp]

[chooser]

[debug]
# Uncomment the line below to turn on debugging
# More verbose logs
# Additionally lets the X server dump core if it crashes
#Enable=true
EOF

cat > "$HOST_UNIT_FILE" <<'EOF'
[Unit]
Description=Stand-in for the RemotePC host daemon (test only)

[Service]
ExecStart=/bin/sleep infinity
EOF
systemctl daemon-reload
systemctl start remotepc-host.service

# ---------------------------------------------------------------------------
# Requirements
# ---------------------------------------------------------------------------

echo "== Requirements"
run_installer --bogus
check "unknown option: exits 2"                     rc_is 2

# A copy in /tmp, because nobody may not be able to read the checkout.
install -m 0644 "$INSTALLER" /tmp/setup-remotepc-linuxhost.sh
OUT=$(cd /tmp && runuser -u nobody -- bash /tmp/setup-remotepc-linuxhost.sh --no-reboot 2>&1); RC=$?
rm -f /tmp/setup-remotepc-linuxhost.sh
check "not root: exits 2"                           rc_is 2
check "not root: says so"                           out_has "must be run as root"

mv "$GDM_CONF" "$GDM_CONF.hidden"
run_installer --no-reboot
check "no GDM3: exits 2"                            rc_is 2
check "no GDM3: says so"                            out_has "GDM3"
mv "$GDM_CONF.hidden" "$GDM_CONF"

systemctl stop remotepc-host.service
mv "$HOST_UNIT_FILE" "$HOST_UNIT_FILE.hidden"
systemctl daemon-reload
run_installer --no-reboot
check "no RemotePC host: exits 2"                   rc_is 2
check "no RemotePC host: says so"                   out_has "install the RemotePC host first"
check "no RemotePC host: GDM config untouched"      grep -q '^#WaylandEnable=false$' "$GDM_CONF"
mv "$HOST_UNIT_FILE.hidden" "$HOST_UNIT_FILE"
systemctl daemon-reload
systemctl start remotepc-host.service

# ---------------------------------------------------------------------------
# First run
# ---------------------------------------------------------------------------

echo "== First run"
run_installer --no-reboot
check "first run: exits 0"                          rc_is 0
check "first run: Wayland turned off"               grep -q '^WaylandEnable=false$' "$GDM_CONF"
check "first run: commented line gone"              test "$(grep -c 'WaylandEnable' "$GDM_CONF")" -eq 1
check "first run: backup made"                      test -f "$GDM_CONF.bak-$(date +%Y-%m-%d)"
check "first run: backup is the original"           grep -q '^#WaylandEnable=false$' "$GDM_CONF.bak-$(date +%Y-%m-%d)"
check "first run: asks for a reboot"                out_has "Reboot needed"
check "first run: drop-in loaded"                   dropin_loaded
check "first run: watchdog installed"               test -x "$WATCHDOG"
check "first run: first check 2 minutes after boot" grep -q '^OnBootSec=2min$' "$WD_TIMER"
check "first run: timer enabled"                    systemctl is-enabled --quiet remotepc-watchdog.timer
check "first run: timer active"                     systemctl is-active --quiet remotepc-watchdog.timer
check "first run: units verify"                     systemd-analyze verify /etc/systemd/system/remotepc-watchdog.service /etc/systemd/system/remotepc-watchdog.timer
check "first run: --status reports no connection"   status_none

# ---------------------------------------------------------------------------
# The watchdog restarts a host with no connection on the second check
# ---------------------------------------------------------------------------

echo "== Watchdog"
# Stop the timer so only these checks run, and start from no strike.
systemctl stop remotepc-watchdog.timer
wait_watchdog
rm -f "$STRIKE"

# The runner booted minutes ago, inside the watchdog's early-boot window.
# A test-only drop-in points the watchdog at a fake uptime so both rules can
# be tested; it is removed before --uninstall.
mkdir -p "$TEST_DROPIN_DIR"
printf '[Service]\nEnvironment=REMOTEPC_WATCHDOG_UPTIME_FILE=%s\n' "$FAKE_UPTIME" \
    > "$TEST_DROPIN_DIR/50-test-uptime.conf"
systemctl daemon-reload
echo "3600.00 0.00" > "$FAKE_UPTIME"
before=$(invocation)

systemctl start remotepc-watchdog.service
wait_watchdog
check "first check: strike recorded"                test -f "$STRIKE"
check "first check: host not restarted"             test "$(invocation)" = "$before"

systemctl start remotepc-watchdog.service
wait_watchdog
check "second check: host restarted"                test "$(invocation)" != "$before"
check "second check: strike cleared"                test ! -f "$STRIKE"
check "second check: logged"                        restart_logged
check "restart waited for DNS (ExecStartPre ran)"   dns_wait_ran

echo "130.00 0.00" > "$FAKE_UPTIME"
rm -f "$STRIKE"
before=$(invocation)
systemctl start remotepc-watchdog.service
wait_watchdog
check "early boot: restarted on the first miss"     test "$(invocation)" != "$before"
check "early boot: no strike recorded"              test ! -f "$STRIKE"
check "early boot: logged"                          early_logged
echo "3600.00 0.00" > "$FAKE_UPTIME"

systemctl stop remotepc-host.service
rm -f "$STRIKE"
systemctl start remotepc-watchdog.service
wait_watchdog
check "stopped host: left stopped"                  host_stopped
systemctl start remotepc-host.service

# ---------------------------------------------------------------------------
# Second run: nothing left to change
# ---------------------------------------------------------------------------

echo "== Second run"
before_conf=$(sha256sum "$GDM_CONF")
run_installer --no-reboot
check "second run: exits 0"                         rc_is 0
check "second run: GDM config not changed"          test "$(sha256sum "$GDM_CONF")" = "$before_conf"
check "second run: says no change"                  out_has "already has WaylandEnable=false - no change"
check "second run: files unchanged"                 test "$(printf '%s\n' "$OUT" | grep -c ' unchanged$')" -eq 4
check "second run: no reboot needed"                no_reboot_msg
check "second run: timer active again"              systemctl is-active --quiet remotepc-watchdog.timer

# ---------------------------------------------------------------------------
# --uninstall
# ---------------------------------------------------------------------------

echo "== Uninstall"
rm -rf "$TEST_DROPIN_DIR" "$FAKE_UPTIME"
systemctl daemon-reload

run_installer --restore-wayland
check "--restore-wayland alone: exits 2"            rc_is 2
check "--restore-wayland alone: says why"           out_has "only works together with --uninstall"

before=$(invocation)
run_installer --uninstall --no-reboot
check "uninstall: exits 0"                          rc_is 0
check "uninstall: timer gone"                       timer_gone
check "uninstall: files removed"                    files_gone
check "uninstall: drop-in no longer loaded"         dropin_gone
check "uninstall: host not restarted"               test "$(invocation)" = "$before"
check "uninstall: Wayland still off"                grep -q '^WaylandEnable=false$' "$GDM_CONF"
check "uninstall: no reboot needed"                 no_reboot_msg

run_installer --uninstall --no-reboot
check "second uninstall: exits 0"                   rc_is 0
check "second uninstall: nothing left to remove"    test "$(printf '%s\n' "$OUT" | grep -c ' not present$')" -eq 5

run_installer --uninstall --restore-wayland --no-reboot
check "restore Wayland: exits 0"                    rc_is 0
check "restore Wayland: line commented out again"   wayland_on
check "restore Wayland: asks for a reboot"          out_has "Reboot needed"

run_installer --uninstall --restore-wayland --no-reboot
check "restore Wayland again: no change"            out_has "has no WaylandEnable=false - no change"
check "restore Wayland again: no reboot needed"     no_reboot_msg

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures test(s) failed"
    exit 1
fi
echo "All tests passed"
