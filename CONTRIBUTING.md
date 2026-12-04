# Contributing to Setup-RemotePCLinuxHost

This guide is for anyone changing the script. It covers how it works, the
rules it follows, how to test it, and how a version is published. For using
it, see the [README](README.md).

The repository is public. Never put real hostnames, IP addresses, user names
or organization names in code, tests, examples or commit messages. Use
placeholders such as `pc01.example.com`, `admin`, and documentation addresses
(`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`, `2001:db8::/32`).

## Repository layout

| Path | Contents |
| --- | --- |
| `setup-remotepc-linuxhost.sh` | The installer. It embeds every file it installs |
| `tests/extract-embedded.sh` | Prints one embedded file (`WATCHDOG`, `SERVICE`, `TIMER`, `DROPIN`) |
| `tests/test-watchdog.sh` | Watchdog tests with stubbed `systemctl`, `getent`, `pgrep`, `ss` and `id`; run anywhere |
| `tests/test-installer.sh` | Installer tests that change the system; CI or a throwaway VM only |
| `.github/workflows/ci.yml` | Runs the linters and both test suites on every push |
| `CHANGELOG.md` | Changes per version ([Keep a Changelog](https://keepachangelog.com/)) |
| `TODO.md` | Planned work |

## Branches and pull requests

Nothing is committed to `main` directly. Every change, including docs and
version bumps, goes on its own branch and reaches `main` through a pull
request that the repository owner reviews and merges.

- Name the branch after the kind of change: `feat/...`, `fix/...`,
  `docs/...`, `test/...`, `ci/...`, `chore/...`, or `release/vX.Y.Z`.
- Push the branch and open a pull request against `main`
  (`gh pr create --base main`). Describe what changed, why, and how it was
  tested.
- Only the owner merges. GitHub doesn't let anyone approve their own pull
  request, so the ruleset requires no approving review: the owner's merge is
  the approval. Never merge a pull request on the owner's behalf.

A ruleset on `main` enforces this, with no bypass list:

| Rule | Effect |
| --- | --- |
| Pull request required | No direct pushes to `main` |
| Required status checks | Lint, Watchdog (dash), Watchdog (bash) and Installer must pass, on a branch that is up to date with `main` |
| Conversations resolved | Every review comment is resolved before merging |
| No force pushes, no deletion | `main`'s history can't be rewritten or removed |

Tags are not covered by the ruleset; they are created only as part of
[Publishing a version](#publishing-a-version).

## Design rules

- **One self-contained file.** The installer embeds the watchdog script, its
  service and timer, and the drop-in as quoted here-documents, so a single
  file can be copied to a PC and run. Each embedded file starts on a line
  ending in `<<'NAME'` and ends at a line that is exactly `NAME`;
  `tests/extract-embedded.sh` relies on that.
- **Safe to run again.** Every step checks first and reports `no change` or
  `unchanged`. Files are only rewritten when their content differs, and the
  PC only restarts when `custom.conf` actually changed.
- **Never interrupt a session.** The installer never restarts
  `remotepc-host.service`; a new drop-in takes effect at the next start. The
  watchdog never restarts it while the daemon holds any connection to an
  outside address.
- **The watchdog does nothing it can't justify.** It acts on one miss only
  in the first 10 minutes after boot, otherwise only after two misses in a
  row; does nothing while DNS is down; and leaves a service that was stopped
  on purpose alone.
- **Uninstalling leaves the display setting alone.** `--uninstall` removes
  what steps 2 and 3 installed; it turns Wayland back on only with
  `--restore-wayland`, by commenting the line out (the stock state) rather
  than restoring an old backup, so later edits to the file survive.
- **Compatibility.** The installer is bash. The watchdog is POSIX `sh`, since
  systemd runs it with `/bin/sh` (dash on Debian and Ubuntu): no bashisms.
- **ASCII only** in the scripts. Line endings are LF (`.gitattributes`).
- **Script headers** carry DATE CREATED, VERSION#, LAST REVISION, AUTHOR and
  AI COLLABORATOR. Comments recording a design decision made with Claude
  start with `# CLAUDE:`.

## How it works

### Why unattended connections drop

GNOME's display manager, GDM3, starts Wayland sessions by default. RemotePC's
host for Linux can't take over a Wayland session unattended: someone at the
PC has to approve each incoming session, and there is no access before login.
An unattended connection therefore closes as soon as it opens.

Uncommenting `WaylandEnable=false` in `/etc/gdm3/custom.conf` makes GDM start
the login screen, and every desktop, on Xorg. The installer rewrites every
`WaylandEnable` line (commented or not) to `WaylandEnable=false`, adds the
line under `[daemon]` if there is none, and adds a `[daemon]` section if
needed. The original file is kept as `custom.conf.bak-YYYY-MM-DD`.

On Xorg, the RemotePC daemon (root) starts a helper for the session on the
display (`nativeEventListeners.js`, run as `gdm` at the login screen and as
the user on a desktop). On Wayland that helper never starts.

### Why the host shows offline after a boot

The RemotePC daemon runs as root (`remotepc-host.service`) and keeps a TLS
connection to RemotePC's servers. That connection is what makes the PC show
online. After a boot, its journal can show:

```text
Broker connection not yet established, skipping session update to broker. Will be sent on broker connect.
online event detected from ping
Network online event received. Host is configured. Auto configuring again. OnlyBroker
```

and then nothing more about the broker: no error, no retry, no connection.
Restarting the service connects it within seconds. When it happens, it
happens right after a boot, which is why the watchdog's first check runs 2
minutes after boot and restarts on the first miss in that window.

The service already starts after `network-online.target`, but with a USB
Wi-Fi adapter that target can be reached before the link is up. The
`10-wait-for-dns.conf` drop-in makes the service wait (up to 80 s) until DNS
resolves `www.remotepc.com`. On the test machines the daemon still came up
without a connection after a boot where DNS was already working, so the
drop-in alone is not the fix. The watchdog is. The drop-in is kept anyway:
it costs nothing when DNS is ready, and it stops a slow network from making
the daemon's first attempt fail.

### The watchdog

`remotepc-watchdog.timer` runs `remotepc-watchdog.service` 2 minutes after
boot and then every 5 minutes. Each run of `remotepc-watchdog.sh`:

1. If `remotepc-host.service` is failed, resets it and starts it.
2. If it is not active (stopped on purpose), does nothing.
3. If `www.remotepc.com` doesn't resolve, does nothing: the network is down.
4. Looks for an ESTABLISHED TCP connection owned by any process started from
   `/opt/remotepc-host` (`pgrep -f`) to a non-loopback address (`ss -Htnp`).
   Loopback includes `127.0.0.0/8`, `::1` and `::ffff:127.x.x.x`; the
   daemon's own helpers talk to it over loopback.
5. Connected: clears any strike. Not connected: restarts the service if a
   strike is already recorded in `/run/remotepc-watchdog.strike` (cleared at
   boot, since `/run` is a tmpfs), or if the PC booted less than 600 seconds
   ago (`/proc/uptime`); otherwise records a strike. If the uptime can't be
   read, the two-miss rule applies.

Within the first 10 minutes the checks run at about 2 and 7 minutes, so the
service is restarted at most twice before the two-miss rule takes over.

Steps 1-3 also clear the strike, so the two misses must be consecutive
checks with the network up. `--status` runs only step 4, prints the
connections, and exits 0 if there is one, 1 if not.

Starting the timer on a system that has been up longer than `OnBootSec` runs
the first check straight away, so the installer doesn't also start the
service by hand: two back-to-back checks would skip the 5-minute grace
period.

## Testing

Every pull request, and every push to `main`, runs on GitHub Actions:

| Job | What it checks |
| --- | --- |
| Lint | ShellCheck on the installer, the tests and the extracted watchdog; ASCII only |
| Watchdog | `tests/test-watchdog.sh` under dash and bash |
| Installer | `tests/test-installer.sh` on Ubuntu 24.04 with systemd |

Every change to a script gets a test. Run the watchdog tests locally before
pushing; they need no root and change nothing:

```bash
bash tests/test-watchdog.sh
SH_UNDER_TEST=bash bash tests/test-watchdog.sh
```

`tests/test-installer.sh` runs the installer for real against a stand-in
`remotepc-host.service` (`sleep infinity`) and a stock Ubuntu `custom.conf`.
It checks the requirement errors, the first run, the watchdog's two-strike
and early-boot restarts (with the timer stopped, so only the test's checks
run), a stopped service being left alone, a second run that changes
nothing, and `--uninstall` with and without `--restore-wayland`. A CI runner
has only just booted, so a test-only drop-in on `remotepc-watchdog.service`
points the watchdog at a fake uptime file. It refuses
to run outside CI unless given `--i-understand-this-changes-the-system`, and
refuses wherever `/opt/remotepc-host` or `/etc/gdm3/custom.conf` already
exists. Use a throwaway VM:

```bash
sudo bash tests/test-installer.sh --i-understand-this-changes-the-system
```

Things the tests rely on:

- **The stubs come first in `PATH`.** The watchdog takes its `PATH` from
  `REMOTEPC_WATCHDOG_PATH`, its strike file from `REMOTEPC_WATCHDOG_STRIKE`
  and its uptime from `REMOTEPC_WATCHDOG_UPTIME_FILE` when they are set.
  An installed system never sets them; only the installer test's drop-in
  does.
- **A test must be able to fail.** When adding a check, break the code it
  covers once and confirm the test fails.

## Publishing a version

Every version gets an annotated `vMAJOR.MINOR.PATCH` tag and a GitHub
release. The version bump goes through a pull request like any other change.

1. On a `release/vX.Y.Z` branch, update the version in all three places in
   `setup-remotepc-linuxhost.sh`: the header (`VERSION#` and
   `LAST REVISION`), `VERSION=`, and the embedded watchdog's header. Update
   `DATE CREATED` only for new files.
2. In `CHANGELOG.md`, turn `[Unreleased]` into a section for the new version
   and update the compare links at the bottom.
3. Push the branch and open a pull request. Once the owner has merged it,
   update the local `main` (`git switch main`, `git pull --ff-only`) and
   **wait for CI to pass on that merge commit** on `main`. Don't tag a commit
   CI hasn't passed.
4. Build the release file from that commit in a scratch folder (not the
   working tree) and check it reports the new version:

   ```bash
   git show HEAD:setup-remotepc-linuxhost.sh > setup-remotepc-linuxhost.sh
   bash setup-remotepc-linuxhost.sh --version
   ```

5. Write the checksum in the two-space format (`hash  name`). Git Bash's
   `sha256sum` writes `hash *name`, hence the `sed`:

   ```bash
   sha256sum setup-remotepc-linuxhost.sh | sed 's/ \*/  /' > SHA256SUMS.txt
   ```

6. Create the annotated tag and push it, then create the release with both
   files attached:

   ```bash
   git tag -a vX.Y.Z -m "Setup-RemotePCLinuxHost vX.Y.Z"
   git push origin vX.Y.Z
   gh release create vX.Y.Z setup-remotepc-linuxhost.sh SHA256SUMS.txt \
       --verify-tag --title "Setup-RemotePCLinuxHost vX.Y.Z" --notes-file notes.md
   ```

7. Download the release again (`gh release download vX.Y.Z`) and run
   `sha256sum -c SHA256SUMS.txt` on the downloads.

The script is not code-signed.

## Commit messages

Use [Conventional Commits](https://www.conventionalcommits.org/): `feat:`,
`fix:`, `docs:`, `test:`, `ci:`, `chore:`.
