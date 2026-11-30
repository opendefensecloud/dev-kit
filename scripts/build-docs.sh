#!/usr/bin/env bash
# Build the versioned docs site into site/public.
#
#   /                    the current checkout, labelled "main"
#   /versions/<tag>/     each published release whose tree has a site/
#
# Versions are published releases, not tags: a burned tag (docs/RELEASES.md)
# has no release and gets no docs. Each release is built from its own site/
# and docs/, so its pages describe what that release ships. The version
# dropdown is injected into every build as site/config/_default/menus.json,
# so even an old release lists the newest. Hugo replaces a menu from there
# rather than appending to the one in hugo.toml, so the file carries that
# tree's own menu entries too.
#
# Only the current checkout fails on a Hugo warning. A released tree cannot be
# fixed anymore, and a newer Hugo deprecating something in it must not block
# every later deploy.
#
# ponytail: every release is rebuilt on every run, seconds each; build only the
# latest patch per minor if that ever gets slow.
#
# Needs git, gh (authenticated, GH_TOKEN in CI), jq, hugo and go.
set -euo pipefail

BASE_URL="${BASE_URL:-https://opendefensecloud.github.io/dev-kit}"
BASE_URL="${BASE_URL%/}"
out="$PWD/site/public"

# A checked assignment: a failed lookup must stop the build, not deploy a site
# without its versions. An empty list is fine.
releases="$(gh release list --exclude-drafts --limit 200 --json tagName -q '.[].tagName')"
tags=()
while read -r t; do
  [ -n "$t" ] || continue
  if git cat-file -e "$t:site/hugo.toml" 2> /dev/null; then tags+=("$t"); fi
done <<< "$releases"

tmp="$(mktemp -d)"
cleanup() {
  for t in "${tags[@]}"; do git worktree remove --force "$tmp/$t" 2> /dev/null || true; done
  rm -rf "$tmp" site/config/_default/menus.json
}
trap cleanup EXIT

# menu <tree> <label>: the tree's own main menu plus the dropdown, labelled
# with the version being built. Not written until a release has docs, since a
# dropdown with "main" as its only entry says nothing.
menu() {
  local file="$1/site/config/_default/menus.json" json
  rm -f "$file"
  [ "${#tags[@]}" -gt 0 ] || return 0
  # Into a variable first: redirecting straight into $file would create it
  # empty before hugo config reads the config directory.
  json="$(hugo config --source "$1/site" --format json | jq --arg label "$2" --arg base "$BASE_URL" '
    (.menus.main // []) as $own
    | {main: ($own
        + [{identifier: "versions", name: $label, weight: (($own | map(.weight // 0) | max // 0) + 1)}]
        + [$ARGS.positional[] | {parent: "versions", name: .,
            url: (if . == "main" then "\($base)/" else "\($base)/versions/\(.)/" end)}])}
  ' --args main "${tags[@]}")"
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$json" > "$file"
}

# build <tree> <label> <base url> <destination> [hugo flags...]
build() {
  local tree="$1" label="$2" base="$3" dest="$4"
  shift 4
  menu "$tree" "$label"
  # ref: links to repository files point at the version being read.
  HUGO_PARAMS_REF="$label" hugo build --source "$tree/site" --minify \
    --baseURL "$base" --destination "$dest" "$@"
}

rm -rf "$out"
build . main "$BASE_URL/" "$out" --panicOnWarning
for t in "${tags[@]}"; do
  git worktree add --quiet --detach "$tmp/$t" "$t"
  build "$tmp/$t" "$t" "$BASE_URL/versions/$t/" "$out/versions/$t"
done
