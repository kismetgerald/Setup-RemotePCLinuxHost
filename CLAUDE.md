# Setup-RemotePCLinuxHost

The design rules, how the script works, testing and publishing are all in
CONTRIBUTING.md, imported here so there is one copy to maintain:

@CONTRIBUTING.md

## Notes for Claude

- Never commit to `main`. Work on a new branch (see "Branches and pull
  requests" in CONTRIBUTING.md), push it, and open a pull request with
  `gh pr create --base main`. The owner reviews and merges every pull
  request; never merge one yourself, and never try to bypass the ruleset on
  `main`.
- Keep README.md for people using the script. Anything about internals,
  testing or releasing goes in CONTRIBUTING.md.
- The repository is public: no real hostnames, IP addresses, user names or
  names of people, in code, tests, docs or commit messages.
- Every script change needs a test. Run `bash tests/test-watchdog.sh` (and
  with `SH_UNDER_TEST=bash`) before pushing. `tests/test-installer.sh`
  changes the system: it runs in CI, or on a throwaway VM; never run it on
  this PC or a real host.
- The watchdog is embedded in the installer. Edit it there, keep it POSIX
  `sh`, and keep the `<<'WATCHDOG'` / `WATCHDOG` boundary lines intact.
- Bump the version in all three places listed in CONTRIBUTING.md, and add a
  `LAST REVISION` line describing the change.
- Mark design decisions in script comments with `# CLAUDE:`.
- The planned work is in TODO.md; tick items off there as they are done.
