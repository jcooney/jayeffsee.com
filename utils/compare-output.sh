#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Compares two built Hugo sites and fails if the rendered output differs.
#
#   utils/compare-output.sh BASE_PUBLIC HEAD_PUBLIC
#
# CI uses it on dependency-update branches: it builds main and the branch, then
# calls this to confirm a toolchain bump (Hugo, Dart Sass, ...) changed nothing
# a visitor would see.
#
# Normalisation, so only real differences show up:
#   - the <meta name=generator> tag is removed, because it carries the Hugo
#     version and so differs on every Hugo bump
#   - fingerprint hashes in asset filenames and integrity="sha256-..." are
#     masked, so a changed stylesheet shows as a diff of its contents instead
#     of a wall of renamed files and changed hashes
#   - HTML, XML and CSS are split into short lines, so diffs are readable
#
# Exit status: 0 identical, 1 different. Not a visual comparison: a CSS change
# that leaves the markup alone is only caught if the built CSS file differs.
#------------------------------------------------------------------------------

set -euo pipefail

[ "$#" -eq 2 ] || { echo "usage: $0 BASE_PUBLIC HEAD_PUBLIC" >&2; exit 2; }
base=$1 head=$2
[ -d "$base" ] && [ -d "$head" ] || { echo "both arguments must be directories" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

normalise() { # SRC DST
  cp -r "$1" "$2"
  # asset.min.<64 hex>.ext -> asset.min.HASH.ext
  find "$2" -type f -regextype posix-extended -regex '.*\.[0-9a-f]{64}\.[a-z0-9]+' -print0 |
    while IFS= read -r -d '' f; do
      mv "$f" "$(printf '%s' "$f" | sed -E 's#\.[0-9a-f]{64}\.#.HASH.#')"
    done
  find "$2" -type f \( -name '*.html' -o -name '*.xml' -o -name '*.css' \) -print0 |
    while IFS= read -r -d '' f; do
      sed -E \
        -e 's#<meta name="?generator"? content="?Hugo[^>]*>##g' \
        -e 's#Hugo -- [0-9][0-9.]*#Hugo#g' \
        -e 's#\.[0-9a-f]{64}\.#.HASH.#g' \
        -e 's#integrity="?sha[0-9]+-[A-Za-z0-9+/=]+"?#integrity=HASH#g' \
        -e 's#>#>\n#g' -e 's#\}#}\n#g' "$f" >"$f.norm"
      mv "$f.norm" "$f"
    done
}

normalise "$base" "$tmp/base"
normalise "$head" "$tmp/head"

if diff -ru "$tmp/base" "$tmp/head" >"$tmp/diff"; then
  echo "Rendered output is identical to main ($(find "$tmp/head" -type f | wc -l) files compared)."
  exit 0
fi

{
  echo "## Rendered output differs from main"
  echo
  echo '```'
  { diff -rq "$tmp/base" "$tmp/head" || true; } | sed "s#$tmp/base#main#; s#$tmp/head#branch#" | head -50 || true
  echo '```'
  echo
  echo '<details><summary>Diff (first 300 lines)</summary>'
  echo
  echo '```diff'
  sed "s#$tmp/base#main#; s#$tmp/head#branch#" "$tmp/diff" | head -300 || true
  echo '```'
  echo '</details>'
} | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
exit 1
