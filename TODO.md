# Setup-RemotePCLinuxHost to-do

Work through these in order. Tick an item when it is merged, and record
user-visible changes in [CHANGELOG.md](CHANGELOG.md).

## v1.1.0: shorter offline time after a boot

- [ ] **1. Faster recovery after boot.** Today a PC that boots without a
  connection stays offline for about 10 minutes (first check at 5 minutes,
  restart at the second). Run the first check 2 minutes after boot, and
  within the first 10 minutes after boot restart on the first miss instead
  of the second. Outside that window, keep the two-miss rule. Tests for both.
- [ ] **2. `--uninstall`.** Remove the watchdog, its units and the drop-in.
  Leave `custom.conf` as it is unless asked (`--restore-wayland`), since
  going back to Wayland breaks unattended access again.
- [ ] **3. Decide on the DNS wait.** Keep or remove `10-wait-for-dns.conf`,
  based on the watchdog's journal on real PCs: if the daemon still comes up
  without a connection after boots where DNS was ready, the wait adds
  nothing.
- [ ] **4. Release v1.1.0.**

## Later

- [ ] **5. Report the boot problem to RemotePC.** The daemon logs
  `Auto configuring again. OnlyBroker` after boot and never connects until it
  is restarted. A fix on their side would make the watchdog a fallback
  rather than the cure.
- [ ] **6. Releases without Xorg.** GNOME 50 (Ubuntu 26.04 and what is built
  on it) has no Xorg session. Track RemotePC's unattended Wayland support,
  and make the installer stop with a clear message where no Xorg session is
  installed.
