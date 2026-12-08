#!/usr/bin/env bash
# Builds Muter from a pinned commit into DIR and, on GitHub Actions, puts DIR/bin on PATH.
#
# Muter 17, the latest release, generates code that does not compile in a module built with
# default MainActor isolation (RadarUI), so every mutation run that touches RadarUI fails.
# The fix (muter-mutation-testing/muter#353) is merged but not yet released. Muter has no
# release binaries, so CI builds this commit from source. Move to the Homebrew tap once a
# release includes the fix.
#
#   scripts/install-muter.sh DIR
set -euo pipefail

commit=1438ca90fe4f56ba0654109a6d92ba373a492e5b

dir="${1:?usage: install-muter.sh <dir>}"
src="$(mktemp -d)"
trap 'rm -rf -- "$src"' EXIT

git -C "$src" init -q
git -C "$src" fetch -q --depth 1 https://github.com/muter-mutation-testing/muter.git "$commit"
git -C "$src" checkout -q FETCH_HEAD
make -C "$src" install prefix="$dir" >/dev/null
echo "✓ muter $("$dir/bin/muter" --version) ($commit)"

if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "$dir/bin" >> "$GITHUB_PATH"
fi
