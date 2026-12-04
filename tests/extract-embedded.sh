#!/usr/bin/env bash
#
# Print one of the files embedded in setup-remotepc-linuxhost.sh, so it can be
# tested or linted on its own. NAME is the here-document delimiter used in the
# installer: WATCHDOG, SERVICE, TIMER or DROPIN.
#
# Usage:  bash tests/extract-embedded.sh NAME > FILE
#
# Exits 1 if NAME is not found.

set -euo pipefail

name=${1:?usage: extract-embedded.sh WATCHDOG|SERVICE|TIMER|DROPIN}
installer="$(dirname "$0")/../setup-remotepc-linuxhost.sh"

# The block starts on the line ending in <<'NAME' and ends at a line that is
# exactly NAME; both boundary lines are dropped.
body=$(sed -n "/<<'$name'\$/,/^$name\$/p" "$installer" | sed '1d;$d')
if [ -z "$body" ]; then
    echo "extract-embedded.sh: no embedded file named $name" >&2
    exit 1
fi
printf '%s\n' "$body"
