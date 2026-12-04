#!/usr/bin/env bash
#
# Tests for remotepc-watchdog.sh, the watchdog embedded in
# setup-remotepc-linuxhost.sh. systemctl, getent, pgrep, ss and id are
# replaced by stubs, so the tests run anywhere, need no root and change
# nothing on the system.
#
# Usage:  bash tests/test-watchdog.sh
#
# Set SH_UNDER_TEST to run the watchdog with a different shell (default: sh,
# which is dash on Debian and Ubuntu). Exits 1 if any test fails.

set -u

cd "$(dirname "$0")/.." || exit 1
SH_UNDER_TEST=${SH_UNDER_TEST:-sh}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
failures=0

WD=$TMP/remotepc-watchdog.sh
bash tests/extract-embedded.sh WATCHDOG > "$WD" || exit 1

# ---------------------------------------------------------------------------
# Stubs. Their behavior comes from STUB_* variables; systemctl logs every call.
# ---------------------------------------------------------------------------

mkdir "$TMP/bin"
cat > "$TMP/bin/systemctl" <<'EOF'
#!/bin/sh
echo "systemctl $*" >> "$STUB_LOG"
case $1 in
    is-failed) [ "$STUB_STATE" = failed ] ;;
    is-active) [ "$STUB_STATE" = active ] ;;
    *)         exit 0 ;;
esac
EOF
cat > "$TMP/bin/getent" <<'EOF'
#!/bin/sh
[ "$STUB_DNS" = up ]
EOF
cat > "$TMP/bin/pgrep" <<'EOF'
#!/bin/sh
[ -n "$STUB_PIDS" ] && echo "$STUB_PIDS"
EOF
cat > "$TMP/bin/ss" <<'EOF'
#!/bin/sh
cat "$STUB_SS"
EOF
cat > "$TMP/bin/id" <<'EOF'
#!/bin/sh
echo "$STUB_UID"
EOF
chmod +x "$TMP/bin/"*

# ss output (ss -Htnp state established). Documentation addresses only.
cat > "$TMP/ss-outside" <<'EOF'
0      0      192.168.1.20:39414     203.0.113.10:443     users:(("remotepc-host",pid=1938,fd=43))
0      0      127.0.0.1:37647        127.0.0.1:51000      users:(("remotepc-host",pid=1938,fd=20))
EOF
cat > "$TMP/ss-loopback" <<'EOF'
0      0      127.0.0.1:37647        127.0.0.1:51000      users:(("remotepc-host",pid=1938,fd=20))
0      0      [::1]:38527            [::1]:51001          users:(("remotepc-host",pid=10023,fd=21))
0      0      [::ffff:127.0.0.1]:38527 [::ffff:127.0.0.1]:51002 users:(("remotepc-host",pid=1938,fd=22))
0      0      192.168.1.20:52000     198.51.100.7:443     users:(("chrome",pid=4242,fd=30))
EOF
cat > "$TMP/ss-ipv6-outside" <<'EOF'
0      0      [2001:db8::20]:40000   [2001:db8::10]:443   users:(("remotepc-host",pid=1938,fd=44))
EOF
cat > "$TMP/ss-other-pid" <<'EOF'
0      0      192.168.1.20:39414     203.0.113.10:443     users:(("remotepc-host",pid=19380,fd=43))
EOF

STRIKE=$TMP/strike
UPTIME_FILE=$TMP/uptime
export STUB_LOG=$TMP/systemctl.log

# run_wd [ARGS...]: run the watchdog with the current STUB_* settings.
# Sets OUT (stdout and stderr) and RC.
run_wd() {
    : > "$STUB_LOG"
    OUT=$(env REMOTEPC_WATCHDOG_PATH="$TMP/bin:/usr/bin:/bin" \
              REMOTEPC_WATCHDOG_STRIKE="$STRIKE" \
              REMOTEPC_WATCHDOG_UPTIME_FILE="$UPTIME_FILE" \
              STUB_STATE="$STATE" STUB_DNS="$DNS" STUB_PIDS="$PIDS" \
              STUB_SS="$SS" STUB_UID="$UID_" STUB_LOG="$STUB_LOG" \
              "$SH_UNDER_TEST" "$WD" "$@" 2>&1)
    RC=$?
}

# Defaults for each test: a healthy, connected host, no strike recorded, and
# an hour since boot (outside the early-boot window).
reset() {
    STATE=active DNS=up PIDS=1938 SS=$TMP/ss-outside UID_=0
    rm -f "$STRIKE"
    uptime_is 3600.42
}

uptime_is() { printf '%s 12345.67\n' "$1" > "$UPTIME_FILE"; }

check() {   # check NAME COMMAND...: pass if COMMAND succeeds
    local name=$1
    shift
    if "$@"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name"
        printf '     output: %s\n' "$OUT"
        failures=$((failures + 1))
    fi
}

has_strike()   { [ -f "$STRIKE" ]; }
no_strike()    { [ ! -f "$STRIKE" ]; }
restarted()    { grep -q "^systemctl restart remotepc-host.service$" "$STUB_LOG"; }
not_restarted() { ! grep -qE "^systemctl (restart|start) " "$STUB_LOG"; }
out_has()      { printf '%s' "$OUT" | grep -qF -- "$1"; }
rc_is()        { [ "$RC" -eq "$1" ]; }
silent()       { [ -z "$OUT" ]; }
no_error_text() { ! printf '%s' "$OUT" | grep -qiE "no such file|cannot open|can't open"; }

echo "Watchdog under test: $SH_UNDER_TEST $WD"

# --- Healthy ---------------------------------------------------------------

reset
run_wd
check "healthy: exits 0"                          rc_is 0
check "healthy: prints nothing"                   silent
check "healthy: records no strike"                no_strike
check "healthy: no restart"                       not_restarted

reset
SS=$TMP/ss-ipv6-outside
run_wd
check "IPv6 outside address counts as connected"  no_strike

# --- No connection: two strikes ------------------------------------------

reset
SS=$TMP/ss-loopback
run_wd
check "first miss: records a strike"              has_strike
check "first miss: no restart yet"                not_restarted
check "first miss: says it will restart"          out_has "will restart remotepc-host.service if still missing"

run_wd
check "second miss: restarts remotepc-host"       restarted
check "second miss: clears the strike"            no_strike
check "second miss: says why"                     out_has "two checks in a row"

reset
touch "$STRIKE"
run_wd
check "connection back: clears the strike"        no_strike
check "connection back: no restart"               not_restarted
check "connection back: says so"                  out_has "is back"

# --- Early boot: one miss is enough -----------------------------------------

reset
SS=$TMP/ss-loopback
uptime_is 130.08
run_wd
check "early boot miss: restarts at once"          restarted
check "early boot miss: records no strike"         no_strike
check "early boot miss: says how long after boot"  out_has "130s after boot - restarting remotepc-host.service"

reset
uptime_is 130.08
run_wd
check "early boot, connected: no restart"          not_restarted
check "early boot, connected: prints nothing"      silent

reset
SS=$TMP/ss-loopback
uptime_is 599.99
run_wd
check "599s after boot: still early"               restarted

reset
SS=$TMP/ss-loopback
uptime_is 600.00
run_wd
check "600s after boot: back to two misses"        has_strike
check "600s after boot: no restart yet"            not_restarted

reset
SS=$TMP/ss-loopback
uptime_is 130.08
DNS=down
run_wd
check "early boot, DNS down: no restart"           not_restarted

reset
SS=$TMP/ss-loopback
rm -f "$UPTIME_FILE"
run_wd
check "uptime unreadable: falls back to two misses" has_strike
check "uptime unreadable: no restart yet"          not_restarted
check "uptime unreadable: no error printed"        no_error_text

reset
SS=$TMP/ss-loopback
printf 'garbage\n' > "$UPTIME_FILE"
run_wd
check "uptime not a number: falls back to two misses" has_strike

# --- What doesn't count as a connection -------------------------------------

reset
SS=$TMP/ss-loopback
run_wd
check "loopback (IPv4, IPv6, mapped) is not a connection" has_strike

reset
SS=$TMP/ss-other-pid
run_wd
check "pid 19380 does not match pid 1938"         has_strike

reset
PIDS=""
run_wd
check "no RemotePC process: counts as no connection" has_strike

# --- When it must not act --------------------------------------------------------

reset
SS=$TMP/ss-loopback
touch "$STRIKE"
DNS=down
run_wd
check "DNS down: no restart"                      not_restarted
check "DNS down: clears the strike"               no_strike
check "DNS down: says it skipped"                 out_has "Cannot resolve"

reset
STATE=inactive
touch "$STRIKE"
run_wd
check "stopped on purpose: left alone"            not_restarted
check "stopped on purpose: clears the strike"     no_strike
check "stopped on purpose: prints nothing"        silent

# --- Failed service -----------------------------------------------------------

reset
STATE=failed
run_wd
check "failed: resets the failure"                grep -q "^systemctl reset-failed remotepc-host.service$" "$STUB_LOG"
check "failed: starts the service"                grep -q "^systemctl start remotepc-host.service$" "$STUB_LOG"
check "failed: says so"                           out_has "failed state"

# --- --status -------------------------------------------------------------------

reset
touch "$STRIKE"
run_wd --status
check "--status connected: exits 0"               rc_is 0
check "--status connected: shows the connection"  out_has "203.0.113.10:443"
check "--status: leaves the strike alone"         has_strike
check "--status: calls no systemctl"              test ! -s "$STUB_LOG"

reset
SS=$TMP/ss-loopback
run_wd --status
check "--status not connected: exits 1"           rc_is 1
check "--status not connected: records no strike" no_strike

# --- Usage ---------------------------------------------------------------------------

reset
UID_=1000
run_wd
check "not root: exits 2"                         rc_is 2
check "not root: calls no systemctl"              test ! -s "$STUB_LOG"

reset
run_wd --bogus
check "unknown option: exits 2"                   rc_is 2

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures test(s) failed"
    exit 1
fi
echo "All tests passed"
