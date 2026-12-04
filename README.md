# Setup-RemotePCLinuxHost

[![CI](https://github.com/kismetgerald/Setup-RemotePCLinuxHost/actions/workflows/ci.yml/badge.svg)](https://github.com/kismetgerald/Setup-RemotePCLinuxHost/actions/workflows/ci.yml)

Make the RemotePC host on a GNOME Linux desktop reachable for unattended
access, and keep it that way.

`setup-remotepc-linuxhost.sh` is a single script you run once, as root, on
each Linux PC you want to reach with RemotePC. It fixes two problems:

| Symptom | Cause | What the script does |
| --- | --- | --- |
| A connection opens and drops at once | The desktop runs on Wayland. There, RemotePC only allows attended sessions (someone at the PC approves each one) and nothing before login. | Turns Wayland off in GDM, so the login screen and every desktop run on Xorg. |
| The PC shows **offline** in RemotePC after a restart, until the RemotePC service is restarted by hand | After a boot, the RemotePC daemon's first attempt to reach its servers can fail, and it doesn't try again. | Installs a watchdog that restarts the RemotePC service when it has no connection to RemotePC's servers: at once in the first 10 minutes after boot, otherwise after two checks in a row. |

It also makes the RemotePC service wait for DNS at boot. That alone didn't
cure the second problem, so the watchdog is what keeps the PC reachable.

## Requirements

- A GNOME desktop with the **GDM3** display manager (`/etc/gdm3/custom.conf`)
  and an Xorg session available.
- **systemd**.
- The **RemotePC host for Linux**, installed and signed in
  (`remotepc-host.service`).
- Root access (`sudo`).

**Tested on:** Zorin OS 18.2 (Ubuntu 24.04 base, GNOME, GDM3) with RemotePC
host 6.12.6. Other Ubuntu 24.04-based GNOME desktops should behave the same
but are untested.

**Not for releases without an Xorg session.** GNOME 50 no longer ships one,
so releases built on it, such as Ubuntu 26.04 (and Zorin OS 19, which is
expected to move to that base), can't use the Wayland fix.

## Installation

Download `setup-remotepc-linuxhost.sh` from the
[Releases page](https://github.com/kismetgerald/Setup-RemotePCLinuxHost/releases),
or clone the repository:

```bash
git clone https://github.com/kismetgerald/Setup-RemotePCLinuxHost.git
```

Copy it to the PC and run it there with `sudo`. From Windows (PowerShell) or
Linux:

```bash
scp setup-remotepc-linuxhost.sh admin@pc01.example.com:/tmp/
ssh admin@pc01.example.com
sudo bash /tmp/setup-remotepc-linuxhost.sh
```

The script prints what it did, step by step, then a short verification. If it
switched the desktop to Xorg, it **restarts the PC after 15 seconds** (press
Ctrl+C to cancel). Anyone logged in on that PC loses their session, so run it
when nobody is using it, or add `--no-reboot` and restart later.

| Option | Description |
| --- | --- |
| `--no-reboot` | Don't restart; print a reminder instead |
| `--uninstall` | Remove the watchdog and the DNS wait (see [Removing it](#removing-it)) |
| `--restore-wayland` | With `--uninstall`: also turn Wayland back on |
| `--help` | Show help |
| `--version` | Show the version |

Running it again is safe: anything already in place is reported as
`no change` or `unchanged`, and the PC only restarts if the display setting
had to change.

### Checking a download

Each release includes `SHA256SUMS.txt`. Download it into the same folder as
the script, then run:

```bash
sha256sum -c SHA256SUMS.txt
```

```powershell
# PowerShell
Get-Content .\SHA256SUMS.txt | ForEach-Object {
    $hash, $file = $_ -split '\s+', 2
    if (Test-Path $file) {
        '{0}: {1}' -f $file, $(if ((Get-FileHash $file -Algorithm SHA256).Hash -eq $hash) { 'OK' } else { 'MISMATCH' })
    }
}
```

## What it changes

| Path | Purpose |
| --- | --- |
| `/etc/gdm3/custom.conf` | `WaylandEnable=false`. The original is kept as `custom.conf.bak-YYYY-MM-DD` |
| `/etc/systemd/system/remotepc-host.service.d/10-wait-for-dns.conf` | Makes the RemotePC service wait up to 80 s for DNS at boot |
| `/usr/local/sbin/remotepc-watchdog.sh` | The watchdog |
| `/etc/systemd/system/remotepc-watchdog.service` | Runs one watchdog check |
| `/etc/systemd/system/remotepc-watchdog.timer` | Runs the check 2 minutes after boot, then every 5 minutes |

The script never restarts the RemotePC service itself, so a remote session in
progress is not cut off.

## Checking that it works

After the restart:

```bash
# The login screen (Class=greeter) and desktops should show Type=x11
for s in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
    loginctl show-session "$s" -p Name -p Class -p Type; echo
done

# RemotePC's connections to its servers; exits 1 if there are none
sudo /usr/local/sbin/remotepc-watchdog.sh --status

# What the watchdog has done
journalctl -t remotepc-watchdog.sh --since yesterday --no-pager
```

Then connect with RemotePC: you should get the login screen, or the user's
desktop if someone is logged in, and the session should stay up.

## The watchdog

It checks 2 minutes after boot, then every 5 minutes, whether the RemotePC
daemon has a connection to an address outside the PC.

- **Connected:** nothing happens and nothing is logged.
- **Not connected, in the first 10 minutes after boot:** it restarts
  `remotepc-host.service` straight away. That is when the daemon comes up
  without a connection and never retries, so a PC that boots offline is
  back about 2 minutes after booting.
- **Not connected, later on:** it notes a first miss. If the next check, 5
  minutes later, still finds no connection, it restarts the service. A slow
  reconnect or a short Wi-Fi drop doesn't trigger a restart.
- **No DNS:** it does nothing, because the network is down and a restart
  wouldn't help.
- **RemotePC service stopped on purpose:** it leaves it stopped.
- **RemotePC service failed:** it clears the failure and starts it.

It never restarts the service while the daemon has any outside connection,
so it doesn't cut off a live session. Everything it does is logged under
`remotepc-watchdog.sh`, as in the `journalctl` command above.

To pause it, for example during maintenance:

```bash
sudo systemctl stop remotepc-watchdog.timer     # pause
sudo systemctl start remotepc-watchdog.timer    # resume
```

## Removing it

```bash
sudo bash /tmp/setup-remotepc-linuxhost.sh --uninstall
```

This stops and removes the watchdog (script, service and timer) and the DNS
wait. The RemotePC service itself isn't restarted, so a session in progress
isn't cut off. The desktop stays on Xorg, because going back to Wayland
breaks unattended access again.

To turn Wayland back on as well, add `--restore-wayland`. It comments out
`WaylandEnable=false` (the stock setting), keeps a backup of the file, and
restarts the PC after 15 seconds unless you also add `--no-reboot`:

```bash
sudo bash /tmp/setup-remotepc-linuxhost.sh --uninstall --restore-wayland
```

Both are safe to run again; anything already gone is reported as
`not present`.

## Good to know

- **Everyone on the PC gets Xorg.** The setting applies to the login screen
  and every user's desktop, not just remote sessions.
- **After a restart, allow about 2 minutes** before the PC shows online, if
  the RemotePC daemon came up without a connection.
- **DNS filters.** If a filter or parental-control schedule blocks RemotePC's
  servers but still answers DNS queries, the watchdog sees DNS working and no
  connection, and restarts the service about every 10 minutes until the block
  ends. That is harmless. Allow RemotePC's domains in the filter to avoid it.
- **Upgrading the desktop.** An upgrade to a release without an Xorg session
  (see [Requirements](#requirements)) brings the dropped connections back.

RemotePC is a trademark of IDrive Inc. This project is not affiliated with or
endorsed by IDrive.

## Versions

This project follows [Semantic Versioning](https://semver.org/).
[CHANGELOG.md](CHANGELOG.md) lists what changed in each version.

## Contributing

To work on the script, see [CONTRIBUTING.md](CONTRIBUTING.md). It covers how
it works, the design rules, testing, and publishing a version.

## License

[MIT](LICENSE.txt) © 2026 Kismet Agbasi
