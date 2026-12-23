#!/usr/bin/env bash
# Fail when a commit that claims to be from the dev-kit bot does more than
# relock flake.lock.
#
#   check-bot-commits.sh <base> <head>
#
# Renovate ignores the bot's commits (gitIgnoredAuthors), and they look routine
# to reviewers. Author and committer are free text, so this looks at what a
# commit claims, not at who signed it: a forged one is caught as well.
set -euo pipefail

base=${1:?usage: $0 <base> <head>}
head=${2:?usage: $0 <base> <head>}

# The bot's login, or its user ID in a noreply address, which is what GitHub
# attributes a commit by.
login='dev-kit-bot[bot]'
id='335510119+'

fail=0
commits=$(git rev-list "$base..$head")
for commit in $commits; do
  who=$(git show -s --format='%an%n%ae%n%cn%n%ce' "$commit")
  [[ ${who,,} == *"$login"* || $who == *"$id"* ]] || continue

  # -m compares a merge with each parent, so a merge as the bot fails as well.
  # A PR can set ignore = all in .gitmodules, which would hide submodule changes.
  changes=$(git diff-tree -r -m --root --no-commit-id --no-renames --ignore-submodules=none --raw "$commit")
  # Only a regular flake.lock, added or modified: not deleted, not a symlink.
  others=$(awk -F '\t' 'NF {
    split($1, meta, " ")
    if ($2 != "flake.lock" || meta[2] != "100644" || meta[5] !~ /^[AM]$/) print meta[5], $2
  }' <<< "$changes" | sort -u | paste -sd , -)
  if [ -n "$others" ]; then
    echo "::error::${commit:0:7} is by the dev-kit bot but does more than update flake.lock: $others"
    fail=1
  fi
done

[ "$fail" -ne 0 ] || echo "No dev-kit bot commit does more than update flake.lock."
exit "$fail"
