#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
TESTDIR="$(mktemp -d)"
trap 'rm -rf "$TESTDIR" "$TESTDIR.bin"' EXIT

BOT='dev-kit-bot[bot] <335510119+dev-kit-bot[bot]@users.noreply.github.com>'
HUMAN='Dev <dev@example.com>'

cd "$TESTDIR"
git init -q -b main .
git config user.name Dev
git config user.email dev@example.com
git config commit.gpgsign false
echo base > flake.lock
echo base > flake.nix
git add .
git commit -qm base

# commit <author> <file>...: changes the files in one commit
commit() {
  local author=$1 file
  shift
  for file in "$@"; do
    mkdir -p "$(dirname "$file")"
    echo "$RANDOM$RANDOM" >> "$file"
  done
  git add -A
  git commit -qm change --author "$author"
}

start() { git switch -q -C pr main; }

fail=0
# check <expected rc> <expected output> <description> [<base> <head>]
check() {
  local out rc=0
  out=$("$ROOT/check-bot-commits.sh" "${4:-main}" "${5:-pr}" 2>&1) || rc=$?
  if [ "$rc" -eq "$1" ] && grep -qF -- "$2" <<< "$out"; then
    echo "ok   $3"
  else
    echo "FAIL $3: rc $rc, output: $out"
    fail=1
  fi
}

start
commit "$HUMAN" flake.nix src/a.go
commit "$BOT" flake.lock
check 0 "No dev-kit bot commit" "a relock on top of someone else's changes passes"

start
commit "$BOT" flake.lock flake.nix
commit "$HUMAN" flake.nix
check 1 "does more than update flake.lock: M flake.nix" "a second file fails, also below later commits"

start
commit "$BOT" sub/flake.lock
check 1 "sub/flake.lock" "a flake.lock elsewhere fails"

start
git mv flake.nix moved.nix
git commit -qm rename --author "$BOT"
check 1 "A moved.nix,D flake.nix" "a rename lists both names"

start
git rm -q flake.nix
git commit -qm delete --author "$BOT"
check 1 "flake.nix" "a deletion fails"

start
git rm -q flake.lock
git commit -qm delete --author "$BOT"
check 1 "D flake.lock" "deleting flake.lock fails"

start
ln -sf flake.nix flake.lock
git commit -qam symlink --author "$BOT"
check 1 "T flake.lock" "turning flake.lock into a symlink fails"

start
chmod +x flake.lock
git commit -qam mode --author "$BOT"
check 1 "M flake.lock" "making flake.lock executable fails"

start
commit 'Someone <335510119+x@users.noreply.github.com>' src/a.go
check 1 "src/a.go" "the bot's user ID is enough"

start
commit 'x <Dev-Kit-Bot[bot]@users.noreply.github.com>' src/a.go
check 1 "src/a.go" "the login matches in any case, without the ID"

start
GIT_COMMITTER_NAME='dev-kit-bot[bot]' commit "$HUMAN" src/a.go
check 1 "src/a.go" "the committer counts too"

start
git switch -q -C side main
commit "$HUMAN" src/b.go
git switch -q pr
commit "$HUMAN" src/a.go
GIT_AUTHOR_NAME='dev-kit-bot[bot]' git merge -q --no-ff -m merge side
check 1 "A src/b.go" "a merge as the bot fails"

start
printf '[submodule "s"]\n\tpath = s\n\turl = ./s\n\tignore = all\n' > .gitmodules
git add .gitmodules
git update-index --add --cacheinfo "160000,$(git rev-parse main),s"
git commit -qm submodule
git update-index --cacheinfo "160000,$(git rev-parse pr),s"
git commit -qm bump --author "$BOT"
check 1 "M s" "a submodule change fails, even if .gitmodules ignores it"
git rm -q --cached s

start
commit "$BOT" "src/a b.go"
check 1 "A src/a b.go" "a file name with a space is listed in full"

mkdir "$TESTDIR.bin"
for tool in awk sort paste; do
  printf '#!/bin/sh\nexit 3\n' > "$TESTDIR.bin/$tool"
  chmod +x "$TESTDIR.bin/$tool"
  PATH="$TESTDIR.bin:$PATH" check 3 "" "a failing $tool fails the check"
  rm "$TESTDIR.bin/$tool"
done

start
commit "$HUMAN" src/a.go
check 0 "No dev-kit bot commit" "other authors may change anything"

check 128 "" "an unknown base fails instead of passing" 0000000000000000000000000000000000000001

exit "$fail"
