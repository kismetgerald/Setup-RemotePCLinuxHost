# Changelog

All notable changes to Setup-RemotePCLinuxHost are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.1.0] - 2026-12-04

### Added

- `--uninstall` removes the watchdog (script, service and timer) and the DNS
  wait. It leaves `/etc/gdm3/custom.conf` alone unless `--restore-wayland`
  is also given, which comments `WaylandEnable=false` out again (keeping a
  backup) and restarts the PC, as the install does. Both are safe to run
  again.

### Changed

- The watchdog's first check runs 2 minutes after boot instead of 5, and in
  the first 10 minutes after boot it restarts `remotepc-host.service` on the
  first miss instead of the second. A PC whose RemotePC daemon comes up
  without a connection is now back online about 2 minutes after booting
  instead of about 10.
- A second backup of `custom.conf` made on the same day gets the time added
  to its name instead of being skipped.

## [1.0.0] - 2026-12-03

### Added

- `setup-remotepc-linuxhost.sh`, a single installer to run as root on each
  PC. It is safe to run again and reports `no change` / `unchanged` for steps
  already in place.
- Xorg instead of Wayland: sets `WaylandEnable=false` in
  `/etc/gdm3/custom.conf` (backup kept as `custom.conf.bak-YYYY-MM-DD`), so
  unattended RemotePC connections no longer drop at once. The PC restarts 15
  seconds later when the file changed; `--no-reboot` skips that.
- `remotepc-host.service` waits up to 80 seconds for DNS at boot
  (`10-wait-for-dns.conf` drop-in).
- Watchdog (`remotepc-watchdog.sh`, with a service and a 5-minute timer):
  restarts `remotepc-host.service` when the daemon has had no connection to
  an outside address on two checks in a row. It does nothing while DNS is
  down, leaves a service stopped on purpose alone, and starts a failed one.
- `remotepc-watchdog.sh --status` shows RemotePC's outside connections
  without changing anything.
- The installer stops with exit code 2, before changing anything, when it
  isn't run as root or when systemd, GDM3 or the RemotePC host is missing.
- Tests for the watchdog (stubbed, run anywhere) and the installer (CI on
  Ubuntu 24.04 with systemd), ShellCheck, and a GitHub Actions workflow.

[Unreleased]: https://github.com/kismetgerald/Setup-RemotePCLinuxHost/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/kismetgerald/Setup-RemotePCLinuxHost/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/kismetgerald/Setup-RemotePCLinuxHost/releases/tag/v1.0.0
