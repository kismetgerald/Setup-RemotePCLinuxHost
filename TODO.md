# Setup-RemotePCLinuxHost to-do

Work through these in order. Tick an item when it is merged, and record
user-visible changes in [CHANGELOG.md](CHANGELOG.md).

## v1.1.0: shorter offline time after a boot

- [x] **1. Faster recovery after boot.** Today a PC that boots without a
  connection stays offline for about 10 minutes (first check at 5 minutes,
  restart at the second). Run the first check 2 minutes after boot, and
  within the first 10 minutes after boot restart on the first miss instead
  of the second. Outside that window, keep the two-miss rule. Tests for both.
- [x] **2. `--uninstall`.** Remove the watchdog, its units and the drop-in.
  Leave `custom.conf` as it is unless asked (`--restore-wayland`), since
  going back to Wayland breaks unattended access again.
- [x] **3. Decide on the DNS wait.** Kept: on two boots DNS was ready at
  once and the daemon failed on one of them anyway, so the wait isn't the
  fix, but it costs nothing and covers a slow network.
- [x] **4. Release v1.1.0.**

## Later

- [x] **5. Report the boot problem to RemotePC.** The daemon logs
  `Auto configuring again. OnlyBroker` after boot and never connects until it
  is restarted. A fix on their side would make the watchdog a fallback
  rather than the cure. Reported to RemotePC support on 2026-12-04, with the
  journal from a failed boot; the Wayland question went in the same report.
- [ ] **6. Releases without Xorg.** GNOME 50 (Ubuntu 26.04 and what is built
  on it) has no Xorg session. Track RemotePC's unattended Wayland support,
  and make the installer stop with a clear message where no Xorg session is
  installed.
