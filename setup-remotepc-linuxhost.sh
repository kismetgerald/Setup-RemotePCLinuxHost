#!/usr/bin/env bash
#
# setup-remotepc-linuxhost.sh - Make the RemotePC host on a GNOME (GDM3) Linux
#                               desktop reachable for unattended access, and
#                               keep it that way.
#
# DATE CREATED:    2026-12-03
# VERSION#:        1.1.0
# LAST REVISION:   2026-12-04 - faster recovery after boot; --uninstall and
#                  --restore-wayland
# AUTHOR:          Kismet Agbasi
# AI COLLABORATOR: Claude (Anthropic)
# Project:         https://github.com/kismetgerald/Setup-RemotePCLinuxHost
# License:         MIT (see LICENSE.txt)
#
# Run as root on the PC that runs the RemotePC host (remotepc-host.service).
# It makes three changes. It is safe to run again: steps already in place are
# left as they are.
#
#   1. Turns Wayland off in GDM (/etc/gdm3/custom.conf), so the login screen
#      and every desktop run on Xorg. On Wayland, RemotePC only accepts
#      attended sessions, so unattended connections drop at once.
#   2. Adds a drop-in that makes remotepc-host.service wait for DNS at boot.
#   3. Installs a watchdog (script, service, timer) that restarts
#      remotepc-host.service when its daemon has no connection to RemotePC's
#      servers: at the first miss in the first 10 minutes after boot,
#      otherwise after two checks in a row, five minutes apart.
#
# If step 1 changed the file, the PC reboots 15 seconds after the checks,
# unless --no-reboot is given. remotepc-host.service is never restarted here,
# so a remote session in progress is not dropped.
#
# --uninstall removes steps 2 and 3 and leaves step 1 in place; with
# --restore-wayland it also turns Wayland back on (and reboots, as above).
#
# Usage:   sudo bash setup-remotepc-linuxhost.sh [--no-reboot]
#          sudo bash setup-remotepc-linuxhost.sh --uninstall [--restore-wayland] [--no-reboot]
#          bash setup-remotepc-linuxhost.sh --help | --version
#
# Exit status: 0 done; 2 usage error or a requirement not met (not root, no
# systemd, no GDM3, no RemotePC host); 1 any other failure.

set -euo pipefail

readonly VERSION="1.1.0"
readonly PROG=${0##*/}

readonly GDM_CONF=/etc/gdm3/custom.conf
readonly HOST_UNIT=remotepc-host.service
readonly DROPIN=/etc/systemd/system/remotepc-host.service.d/10-wait-for-dns.conf
readonly WATCHDOG=/usr/local/sbin/remotepc-watchdog.sh
readonly WD_SERVICE=/etc/systemd/system/remotepc-watchdog.service
readonly WD_TIMER=/etc/systemd/system/remotepc-watchdog.timer
readonly STRIKE=/run/remotepc-watchdog.strike

usage() {
    cat <<EOF
Usage: sudo bash $PROG [--no-reboot]
       sudo bash $PROG --uninstall [--restore-wayland] [--no-reboot]
       bash $PROG --help | --version

Make the RemotePC host on this GNOME (GDM3) desktop reachable for unattended
access:

  1. Turn Wayland off in $GDM_CONF (login screen and desktops
     use Xorg; RemotePC only allows attended sessions on Wayland).
  2. Make $HOST_UNIT wait for DNS at boot.
  3. Install a watchdog that restarts $HOST_UNIT when it has
     no connection to RemotePC's servers: at the first miss in the first 10
     minutes after boot, otherwise after two checks 5 minutes apart.

Safe to run again. If step 1 changed anything, the PC reboots after 15
seconds.

  --no-reboot         Don't reboot; print a reminder instead.
  --uninstall         Remove the watchdog and the DNS wait (steps 2 and 3).
                      The desktop stays on Xorg.
  --restore-wayland   With --uninstall: also turn Wayland back on. Unattended
                      RemotePC connections will drop again.
  --help              Show this help and exit.
  --version           Show the version and exit.
EOF
}

die() {
    echo "$PROG: $*" >&2
    exit 2
}

# install_file MODE PATH: write stdin to PATH (creating its folder) unless
# PATH already has exactly that content. Prints "written" or "unchanged".
install_file() {
    local mode=$1 path=$2 tmp
    tmp=$(mktemp)
    cat > "$tmp"
    if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
        rm -f "$tmp"
        echo "unchanged"
    else
        install -D -m "$mode" "$tmp" "$path"
        rm -f "$tmp"
        echo "written"
    fi
}

# remove_file PATH: delete PATH. Prints "removed" or "not present".
remove_file() {
    if [ -e "$1" ]; then
        rm -f "$1"
        echo "removed"
    else
        echo "not present"
    fi
}

# backup_gdm_conf: copy $GDM_CONF to $GDM_CONF.bak-YYYY-MM-DD (with -HHMMSS
# added if that name is taken) and print the backup's path.
backup_gdm_conf() {
    local backup
    backup="$GDM_CONF.bak-$(date +%Y-%m-%d)"
    [ ! -e "$backup" ] || backup="$backup-$(date +%H%M%S)"
    cp -a "$GDM_CONF" "$backup"
    echo "$backup"
}

# finish REASON: if a reboot is needed, reboot after 15 seconds, or just say
# so with --no-reboot. REASON completes "so the login screen ...".
finish() {
    [ "$need_reboot" = yes ] || return 0
    echo
    if [ "$reboot_allowed" = yes ]; then
        echo "Rebooting in 15 seconds so the login screen $1 - press Ctrl+C to cancel"
        sleep 15
        systemctl reboot
    else
        echo "Reboot needed: the login screen $1 after a restart (sudo systemctl reboot)"
    fi
}

# ---------------------------------------------------------------------------
# Arguments and requirements
# ---------------------------------------------------------------------------

reboot_allowed=yes
mode=install
restore_wayland=no
for arg in "$@"; do
    case $arg in
        --no-reboot)       reboot_allowed=no ;;
        --uninstall)       mode=uninstall ;;
        --restore-wayland) restore_wayland=yes ;;
        --help|-h)         usage; exit 0 ;;
        --version)         echo "$PROG $VERSION"; exit 0 ;;
        *)                 echo "$PROG: unknown option: $arg" >&2; usage >&2; exit 2 ;;
    esac
done
if [ "$restore_wayland" = yes ] && [ "$mode" != uninstall ]; then
    echo "$PROG: --restore-wayland only works together with --uninstall" >&2
    usage >&2
    exit 2
fi

[ "$(id -u)" -eq 0 ] || die "must be run as root: sudo bash $PROG"
[ -d /run/systemd/system ] || die "systemd is not running"
if [ "$mode" = install ] || [ "$restore_wayland" = yes ]; then
    [ -f "$GDM_CONF" ] || die "$GDM_CONF not found - this needs the GDM3 display manager (GNOME)"
fi
if [ "$mode" = install ]; then
    systemctl cat "$HOST_UNIT" >/dev/null 2>&1 \
        || die "$HOST_UNIT not found - install the RemotePC host first"
fi

need_reboot=no

# ---------------------------------------------------------------------------
# --uninstall
# ---------------------------------------------------------------------------

if [ "$mode" = uninstall ]; then
    # CLAUDE: remotepc-host.service is not restarted here either; without the
    # CLAUDE: drop-in it simply stops waiting for DNS from its next start.
    if systemctl cat remotepc-watchdog.timer >/dev/null 2>&1; then
        systemctl disable --now remotepc-watchdog.timer
        echo "[1/3] remotepc-watchdog.timer stopped and disabled"
    else
        echo "[1/3] remotepc-watchdog.timer not present"
    fi
    systemctl stop remotepc-watchdog.service 2>/dev/null || true

    for f in "$WD_TIMER" "$WD_SERVICE" "$WATCHDOG" "$DROPIN"; do
        echo "[2/3] $f $(remove_file "$f")"
    done
    rmdir "${DROPIN%/*}" 2>/dev/null || true    # only if now empty
    rm -f "$STRIKE"
    systemctl daemon-reload
    systemctl reset-failed remotepc-watchdog.service remotepc-watchdog.timer 2>/dev/null || true

    if [ "$restore_wayland" = yes ]; then
        if grep -qE '^[[:space:]]*WaylandEnable[[:space:]]*=[[:space:]]*false[[:space:]]*$' "$GDM_CONF"; then
            backup=$(backup_gdm_conf)
            # CLAUDE: Commenting the line out (the stock state) rather than
            # CLAUDE: restoring an old backup keeps any other change made to
            # CLAUDE: the file since.
            sed -i -E 's/^[[:space:]]*WaylandEnable[[:space:]]*=[[:space:]]*false[[:space:]]*$/#WaylandEnable=false/' "$GDM_CONF"
            echo "[3/3] $GDM_CONF: Wayland turned back on - backup at $backup (takes effect after a reboot)"
            need_reboot=yes
        else
            echo "[3/3] $GDM_CONF has no WaylandEnable=false - no change"
        fi
    else
        echo "[3/3] $GDM_CONF left as it is; add --restore-wayland to turn Wayland back on"
    fi

    finish "switches back to Wayland"
    exit 0
fi

# ---------------------------------------------------------------------------
# 1/4: Xorg instead of Wayland
# ---------------------------------------------------------------------------

# CLAUDE: On Wayland, RemotePC accepts attended sessions only (someone at the
# CLAUDE: PC approves each one) and nothing before login, so unattended
# CLAUDE: connections drop at once. GDM's WaylandEnable=false puts the login
# CLAUDE: screen and every desktop on Xorg.
if grep -qE '^[[:space:]]*WaylandEnable[[:space:]]*=[[:space:]]*false[[:space:]]*$' "$GDM_CONF" \
   && ! grep -qE '^[[:space:]]*WaylandEnable[[:space:]]*=[[:space:]]*true' "$GDM_CONF"; then
    echo "[1/4] $GDM_CONF already has WaylandEnable=false - no change"
else
    backup=$(backup_gdm_conf)
    if grep -qE '^[[:space:]]*#?[[:space:]]*WaylandEnable[[:space:]]*=' "$GDM_CONF"; then
        # The stock file has "#WaylandEnable=false" under [daemon]. Every
        # WaylandEnable line, commented or not, becomes WaylandEnable=false.
        sed -i -E 's/^[[:space:]]*#?[[:space:]]*WaylandEnable[[:space:]]*=.*/WaylandEnable=false/' "$GDM_CONF"
    elif grep -q '^\[daemon\]' "$GDM_CONF"; then
        sed -i '/^\[daemon\]/a WaylandEnable=false' "$GDM_CONF"
    else
        printf '\n[daemon]\nWaylandEnable=false\n' >> "$GDM_CONF"
    fi
    grep -qE '^WaylandEnable=false$' "$GDM_CONF" \
        || { echo "$PROG: could not set WaylandEnable=false in $GDM_CONF" >&2; exit 1; }
    echo "[1/4] $GDM_CONF updated - backup at $backup (takes effect after a reboot)"
    need_reboot=yes
fi

# ---------------------------------------------------------------------------
# 2/4: wait for DNS before the RemotePC daemon starts
# ---------------------------------------------------------------------------

result=$(install_file 0644 "$DROPIN" <<'DROPIN'
# Installed by setup-remotepc-linuxhost.sh
# https://github.com/kismetgerald/Setup-RemotePCLinuxHost
#
# CLAUDE: Wait up to 80 s for DNS to resolve a RemotePC name before the daemon
# CLAUDE: starts, so its first connection attempt isn't made before the network
# CLAUDE: is usable. On its own this did not stop the daemon from staying
# CLAUDE: offline after some boots; remotepc-watchdog.timer recovers that.
# CLAUDE: The leading "-" means the daemon starts anyway if the wait times out.
[Service]
TimeoutStartSec=120
ExecStartPre=-/usr/bin/timeout 80 /bin/sh -c 'until /usr/bin/getent hosts www.remotepc.com >/dev/null 2>&1; do sleep 2; done'
DROPIN
)
if [ "$result" = written ]; then
    echo "[2/4] $DROPIN written (takes effect the next time $HOST_UNIT starts)"
else
    echo "[2/4] $DROPIN unchanged"
fi

# ---------------------------------------------------------------------------
# 3/4: watchdog script, service and timer
# ---------------------------------------------------------------------------

result=$(install_file 0755 "$WATCHDOG" <<'WATCHDOG'
#!/bin/sh
#
# remotepc-watchdog.sh - Restart remotepc-host.service when its daemon has no
#                        connection to RemotePC's servers.
#
# DATE CREATED:    2026-12-03
# VERSION#:        1.1.0
# LAST REVISION:   2026-12-04 - restart on the first miss in the first 10
#                  minutes after boot
# AUTHOR:          Kismet Agbasi
# AI COLLABORATOR: Claude (Anthropic)
# Project:         https://github.com/kismetgerald/Setup-RemotePCLinuxHost
# License:         MIT
#
# Installed by setup-remotepc-linuxhost.sh. remotepc-watchdog.timer runs it
# every 5 minutes.
#
# Usage:   remotepc-watchdog.sh            one check (what the timer runs)
#          remotepc-watchdog.sh --status   show RemotePC's connections to
#                                          outside addresses and change
#                                          nothing; exit 0 if there is one,
#                                          1 if not
#
# Run as root: without it, ss can't see which process owns a connection.

# CLAUDE: Normally the service is restarted only after two checks in a row
# CLAUDE: find no connection (5-10 minutes), so a slow reconnect or a short
# CLAUDE: Wi-Fi drop doesn't trigger it. In the first 10 minutes after boot one
# CLAUDE: miss is enough: that is when the daemon comes up without a
# CLAUDE: connection and never retries, and waiting a second check only keeps
# CLAUDE: the PC offline longer. The REMOTEPC_WATCHDOG_* variables are for the
# CLAUDE: tests; systemd runs this with a clean environment, so they are never
# CLAUDE: set there.

PATH=${REMOTEPC_WATCHDOG_PATH:-/usr/sbin:/usr/bin:/sbin:/bin}
export PATH
UNIT=remotepc-host.service
STRIKE=${REMOTEPC_WATCHDOG_STRIKE:-/run/remotepc-watchdog.strike}
UPTIME_FILE=${REMOTEPC_WATCHDOG_UPTIME_FILE:-/proc/uptime}
PROBE=www.remotepc.com
EARLY_BOOT=600    # seconds after boot during which one miss is enough

# Print every ESTABLISHED TCP connection that a process started from
# /opt/remotepc-host holds to a non-loopback address.
remotepc_links() {
    pids=$(pgrep -d'|' -f /opt/remotepc-host) || return 0
    ss -Htnp state established \
        | grep -E "pid=($pids)," \
        | grep -vE '(^|[[:space:]])(127\.|\[::1\]|\[::ffff:127\.)'
    return 0
}

# Print whole seconds since boot, or nothing if that can't be read.
uptime_seconds() {
    [ -r "$UPTIME_FILE" ] || return 0
    read -r up _ < "$UPTIME_FILE" || return 0
    up=${up%%.*}
    case $up in
        ''|*[!0-9]*) ;;
        *) echo "$up" ;;
    esac
}

if [ "$(id -u)" != 0 ]; then
    echo "${0##*/}: run as root (sudo); ss can't see the RemotePC daemon otherwise" >&2
    exit 2
fi

case ${1:-} in
    "") ;;
    --status)
        links=$(remotepc_links)
        if [ -n "$links" ]; then
            echo "RemotePC is connected:"
            printf '%s\n' "$links"
            exit 0
        fi
        echo "RemotePC has no connection to its servers"
        exit 1
        ;;
    *)
        echo "Usage: ${0##*/} [--status]" >&2
        exit 2
        ;;
esac

# CLAUDE: Crashed, or stopped retrying after its start limit: clear the
# CLAUDE: failure and start it.
if systemctl is-failed --quiet "$UNIT"; then
    echo "$UNIT is in a failed state - resetting and starting it"
    systemctl reset-failed "$UNIT"
    systemctl start "$UNIT"
    rm -f "$STRIKE"
    exit 0
fi

# CLAUDE: Stopped on purpose (maintenance): leave it alone.
if ! systemctl is-active --quiet "$UNIT"; then
    rm -f "$STRIKE"
    exit 0
fi

# CLAUDE: No DNS means no usable network; a restart would not help.
if ! getent hosts "$PROBE" >/dev/null 2>&1; then
    echo "Cannot resolve $PROBE - network not ready, skipping this check"
    rm -f "$STRIKE"
    exit 0
fi

# CLAUDE: Any connection to an outside address counts as healthy, so a live
# CLAUDE: remote session is never cut off.
if [ -n "$(remotepc_links)" ]; then
    if [ -f "$STRIKE" ]; then
        echo "Connection to RemotePC servers is back - no restart needed"
        rm -f "$STRIKE"
    fi
    exit 0
fi

up=$(uptime_seconds)
if [ -f "$STRIKE" ]; then
    echo "No connection to RemotePC servers on two checks in a row - restarting $UNIT"
    rm -f "$STRIKE"
    systemctl restart "$UNIT"
elif [ -n "$up" ] && [ "$up" -lt "$EARLY_BOOT" ]; then
    echo "No connection to RemotePC servers ${up}s after boot - restarting $UNIT"
    systemctl restart "$UNIT"
else
    echo "No connection to RemotePC servers - will restart $UNIT if still missing at the next check"
    touch "$STRIKE"
fi
exit 0
WATCHDOG
)
echo "[3/4] $WATCHDOG $result"

result=$(install_file 0644 "$WD_SERVICE" <<'SERVICE'
# Installed by setup-remotepc-linuxhost.sh
[Unit]
Description=RemotePC host watchdog (checks the host's connection to RemotePC's servers)
Documentation=https://github.com/kismetgerald/Setup-RemotePCLinuxHost
After=remotepc-host.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/remotepc-watchdog.sh
SERVICE
)
echo "[3/4] $WD_SERVICE $result"

result=$(install_file 0644 "$WD_TIMER" <<'TIMER'
# Installed by setup-remotepc-linuxhost.sh
# CLAUDE: First check 2 minutes after boot, when a daemon that came up without
# CLAUDE: a connection should already have one; then every 5 minutes.
[Unit]
Description=Run the RemotePC host watchdog every 5 minutes
Documentation=https://github.com/kismetgerald/Setup-RemotePCLinuxHost

[Timer]
OnBootSec=2min
OnUnitActiveSec=5min
AccuracySec=30s

[Install]
WantedBy=timers.target
TIMER
)
echo "[3/4] $WD_TIMER $result"

# ---------------------------------------------------------------------------
# 4/4: activate and verify
# ---------------------------------------------------------------------------

systemctl daemon-reload
# CLAUDE: When the system has been up longer than OnBootSec, starting the
# CLAUDE: timer runs the first check straight away, so it isn't started by
# CLAUDE: hand as well (two back-to-back checks would skip the grace period).
systemctl enable --now remotepc-watchdog.timer
echo "[4/4] remotepc-watchdog.timer enabled and started"

echo
echo "== Verification"
echo "-- $GDM_CONF"
grep -nE '^[[:space:]]*#?[[:space:]]*WaylandEnable' "$GDM_CONF" || true
echo "-- $HOST_UNIT drop-ins"
systemctl show -p DropInPaths --value "$HOST_UNIT" || true
echo "-- Watchdog timer"
systemctl list-timers remotepc-watchdog.timer --no-pager || true
echo "-- Desktop sessions (Type=x11 after the reboot)"
loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}' | while read -r s; do
    loginctl show-session "$s" -p Name -p Class -p Type --value | paste -sd' ' -
done || true
echo "-- RemotePC's connections to its servers"
"$WATCHDOG" --status || true

finish "switches to Xorg"
