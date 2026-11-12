#!/usr/bin/env bash
# Replace the absolute path of the repository (and the home directory) in generated logs and
# reports with '.' / '~', so committed files carry no machine-specific paths.
# Usage: scripts/scrub_paths.sh            (scrubs tb/*/logs, test/, reports/)
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
grep -rlI -F -e "$ROOT" -e "$HOME" tb/*/logs test reports 2>/dev/null | while read -r f; do
  ROOT_RE="$ROOT" HOME_RE="$HOME" perl -pi -e 's/\Q$ENV{ROOT_RE}\E/./g; s/\Q$ENV{HOME_RE}\E/~/g' "$f"
done
