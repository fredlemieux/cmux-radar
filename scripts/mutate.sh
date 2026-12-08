#!/usr/bin/env bash
# Mutation testing with Muter (docs/standards.md §3.2, §3.7).
#
#   scripts/mutate.sh                 full run (nightly)
#   scripts/mutate.sh --changed BASE  only Swift sources changed since BASE (pull requests)
#
# Fails when the score is below MUTATION_THRESHOLD (default 90).
set -euo pipefail
cd "$(dirname "$0")/.."

threshold="${MUTATION_THRESHOLD:-90}"
mutated_copy="$(cd .. && pwd)/$(basename "$PWD")_mutated"

files=()
if [[ "${1:-}" == "--changed" ]]; then
  base="${2:?usage: mutate.sh --changed <base-ref>}"
  while IFS= read -r file; do files+=("$file"); done < <(
    git diff --name-only --diff-filter=AM "$base"...HEAD -- \
      'Sources/RadarCore/*.swift' 'Sources/RadarCmux/*.swift' 'Sources/RadarSnapshot/*.swift' 'Sources/RadarUI/*.swift' |
      grep -vE 'Sources/RadarCmux/(CmuxSocket|UnixSocket)\.swift|Sources/RadarSnapshot/(Render|AssertSnapshot)\.swift|Sources/RadarUI/(Components/|Theme/Theme\.swift)' || true
  )
  if [[ ${#files[@]} -eq 0 ]]; then
    echo "No mutable sources changed since $base — skipping."
    exit 0
  fi
fi

# Muter needs a config in the repo root; generate it so toolchain-specific flags stay correct.
{
  echo "executable: $(command -v swift)"
  echo "arguments:"
  printf -- '- %s\n' test --skip StorySnapshotTests --scratch-path .build-mutate --disable-get-task-allow-entitlement
  for flag in $(scripts/swift-test-flags.sh); do printf -- '- %s\n' "$flag"; done
  cat <<'YAML'
exclude:
- Package.swift
- Tests
- .build
- .build-mutate
- Sources/RadarUI/Components
- Sources/RadarUI/Theme/Theme.swift
- Sources/RadarStories
- Sources/RadarCatalog
- Sources/RadarApp/RadarApp.swift
- Sources/RadarCmux/CmuxSocket.swift
- Sources/RadarCmux/UnixSocket.swift
- Sources/RadarSnapshot/Render.swift
- Sources/RadarSnapshot/AssertSnapshot.swift
excludeCalls: []
YAML
} > muter.conf.yml

# Mutants may only add warnings; Package.swift keeps warnings as warnings while this is set.
export RADAR_MUTATING=1

# Muter copies the repo; resolve dependencies first so the copy never has to fetch.
swift package --scratch-path .build-mutate resolve >/dev/null
rm -rf -- "$mutated_copy"

args=(run --skip-coverage --format plain)
# `${files[@]+...}` keeps bash 3.2 (stock macOS) happy with `set -u` when the array is empty.
for file in ${files[@]+"${files[@]}"}; do args+=(--files-to-mutate "$file"); done

report="$(mktemp)"
RADAR_SKIP_SNAPSHOTS=1 muter "${args[@]}" | tee "$report" | grep -E 'mutant (killed|survived)|Mutation Score of' || true
rm -rf -- "$mutated_copy"

score="$(sed -nE 's/.*Mutation Score of Test Suite: ([0-9]+)%.*/\1/p' "$report" | tail -1)"
if [[ -z "$score" ]]; then
  # Only mutant lines are echoed above, so show the end of Muter's own output to say why.
  tail -n 60 "$report" >&2
  echo "✗ Muter produced no score; its last output is above." >&2
  exit 1
fi
if (( score < threshold )); then
  echo "✗ Mutation score $score% is below the $threshold% threshold." >&2
  exit 1
fi
echo "✓ Mutation score $score% (threshold $threshold%)"
