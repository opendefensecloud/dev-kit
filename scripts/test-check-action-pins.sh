#!/usr/bin/env bash
set -euo pipefail

# Runs the check-pins steps from action-pins.yml itself (extracted with yq), so
# the test cannot drift from what CI runs.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Keep the developer's git config (commit signing, hooks) out of the test repos.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# step <name>: prints the run script of the check-pins step with that name.
step() {
  local run
  run="$(yq ".jobs.check-pins.steps[] | select(.name == \"$1\") | .run" \
    "$ROOT/.github/workflows/action-pins.yml")"
  [[ -n "$run" ]] || {
    echo "FAIL: step '$1' not found" >&2
    exit 1
  }
  printf '%s\n' "$run"
}

CHECK="$(step "Verify all actions are pinned to a SHA")"
COMMENT_CHECK="$(step "Verify every pin carries only its version comment")"
MOVE_CHECK="$(step "Verify no pin moved to a new commit under the same version")"
CACHIX_CHECK="$(step "Verify only nix-cache uses the Cachix secrets")"

SHA=0123456789abcdef0123456789abcdef01234567
fail=0

# report <want> <got> <description>
report() {
  if [[ "$2" == "$1" ]]; then
    echo "ok   $3"
  else
    echo "FAIL $3: expected $1, got $2"
    fail=1
  fi
}

# Steps run as `bash -eo pipefail`, which `shell: bash` gives in CI.
report bash "$(yq '.defaults.run.shell' "$ROOT/.github/workflows/action-pins.yml")" \
  "steps run with pipefail"

# expect <pass|fail> <description> <file under .github/> <content>: runs the
# SHA check, or the step in $RUN when set.
expect() {
  local want=$1 desc=$2 file=$3 content=$4 dir got
  dir="$(mktemp -d)"
  mkdir -p "$dir/.github/$(dirname "$file")"
  printf '%s\n' "$content" > "$dir/.github/$file"
  if (cd "$dir" && bash -eo pipefail -c "${RUN:-$CHECK}") > /dev/null 2>&1; then got=pass; else got=fail; fi
  rm -rf "$dir"
  report "$want" "$got" "$desc"
}

expect pass "pinned action" workflows/a.yml "      - uses: actions/checkout@$SHA # v7"
expect pass "pinned reusable workflow" workflows/a.yml "    uses: org/repo/.github/workflows/x.yml@$SHA # v1"
expect pass "local action" workflows/a.yml "      - uses: ./.github/actions/foo"
expect pass "quoted local action" workflows/a.yml "      - uses: './.github/actions/foo'"
expect pass "double-quoted pinned action" workflows/a.yml "      - uses: \"actions/checkout@$SHA\" # v7"
expect fail "tag ref" workflows/a.yml "      - uses: actions/checkout@v7"
expect fail "double-quoted tag ref" workflows/a.yml "      - uses: \"actions/checkout@v7\""
expect fail "single-quoted tag ref" workflows/a.yml "      - uses: 'actions/checkout@v7'"
expect fail "extra sequence spacing" workflows/a.yml "      -   uses: actions/checkout@v7"
expect fail "unpinned reusable workflow" workflows/a.yml "    uses: org/repo/.github/workflows/x.yml@main"
expect fail "unpinned composite action" actions/foo/action.yml "    - uses: actions/checkout@v7"
expect fail "SHA only in the comment" workflows/a.yml "      - uses: actions/checkout@main # @$SHA"
expect fail "short SHA" workflows/a.yml "      - uses: actions/checkout@${SHA:0:7}"

RUN=$COMMENT_CHECK
expect pass "version comment" workflows/a.yml "      - uses: actions/checkout@$SHA # v7.0.1"
expect pass "quoted pin with a version comment" workflows/a.yml "      - uses: \"actions/checkout@$SHA\" # v7.0.1"
expect pass "version without a v prefix" workflows/a.yml "      - uses: foo/bar@$SHA # 2.37.0"
expect pass "local action without a comment" workflows/a.yml "      - uses: ./.github/actions/foo"
expect pass "unpinned action, left to the SHA check" workflows/a.yml "      - uses: actions/checkout@v7"
expect fail "no comment" workflows/a.yml "      - uses: actions/checkout@$SHA"
expect fail "empty comment" workflows/a.yml "      - uses: actions/checkout@$SHA #"
expect fail "no space after the hash" workflows/a.yml "      - uses: actions/checkout@$SHA #v7.0.1"
expect fail "zizmor ignore after the version" workflows/a.yml \
  "      - uses: actions/checkout@$SHA # v7.0.1 # zizmor: ignore[known-vulnerable-actions]"
expect fail "zizmor ignore instead of the version" workflows/a.yml \
  "      - uses: actions/checkout@$SHA # zizmor: ignore[known-vulnerable-actions]"
expect fail "another pin and version at the end of the comment" workflows/a.yml \
  "      - uses: actions/checkout@$SHA # v7.0.1 # zizmor: ignore[ref-version-mismatch] @$SHA # v7.0.1"
expect fail "another uses: in the comment" workflows/a.yml \
  "      - uses: actions/checkout@$SHA # v7.0.1 # uses: actions/checkout@$SHA # v7.0.1"
expect pass "unpinned action with a pin in the comment, left to the SHA check" workflows/a.yml \
  "      - uses: actions/checkout@v7 # @$SHA # v7.0.1"
unset RUN

RUN=$CACHIX_CHECK
NC=workflows/nix-cache.yaml
GOOD_ON=$'on:\n  push:\n    branches: [main]\n  workflow_dispatch:\n'
expect pass "nix-cache may use the environment and secrets" $NC "${GOOD_ON}jobs:
  push:
    environment: cachix
    steps:
      - run: echo \${{ secrets.CACHIX_AUTH_TOKEN }}"
expect pass "nix-cache.yml spelling" workflows/nix-cache.yml "${GOOD_ON}jobs:
  push:
    environment: cachix"
expect pass "nix-cache without workflow_dispatch" $NC $'on:\n  push:\n    branches: [main]\njobs:\n  p:\n    environment: cachix'
expect pass "no Cachix use at all" workflows/ci.yml $'on: push
jobs:
  j:
    runs-on: x
    steps:
      - run: make test'
expect pass "setup-nix's own inputs" actions/setup-nix/action.yml "        authToken: \${{ inputs.cachix-auth-token }}"
expect pass "a step named cachix" workflows/ci.yml $'on: push
jobs:
  j:
    runs-on: x
    steps:
      - name: cachix
        run: true'
# job <environment yaml>: a workflow whose one job sets that environment value.
job() { printf 'on: push\njobs:\n  j:\n    runs-on: x\n    environment: %s\n' "$1"; }
expect pass "a job displayed as cachix" workflows/ci.yml $'on: push\njobs:\n  j:\n    name: cachix\n    runs-on: x'
expect pass "another environment" workflows/docs.yml "$(job $'\n      name: github-pages\n      url: ${{ steps.d.outputs.page_url }}')"
expect fail "another workflow names the environment" workflows/ci.yml "$(job cachix)"
expect fail "quoted environment" workflows/ci.yml "$(job '"cachix"')"
expect fail "single-quoted environment" workflows/ci.yml "$(job "'cachix'")"
expect fail "environment as a map" workflows/ci.yml "$(job $'\n      name: cachix')"
expect fail "environment with a trailing comment" workflows/ci.yml "$(job 'cachix # main only')"
expect fail "map name with a trailing comment" workflows/ci.yml "$(job $'\n      name: cachix # x')"
expect fail "environment in capitals" workflows/ci.yml "$(job Cachix)"
expect fail "environment as a flow map" workflows/ci.yml "$(job '{name: CACHIX}')"
expect fail "environment from an expression" workflows/ci.yml "$(job "\${{ 'cachix' }}")"
expect fail "environment through an anchor" workflows/ci.yml $'x: &e cachix\non: push\njobs:\n  j:\n    runs-on: x\n    environment: *e'
expect fail "workflow that doesn't parse" workflows/ci.yml $'jobs: [\n'
expect fail "another workflow reads a Cachix secret" workflows/ci.yml "          token: \${{secrets.CACHIX_SIGNING_KEY}}"
expect fail "a lower-case secret name" workflows/ci.yml "          token: \${{ secrets.cachix_auth_token }}"
expect fail "a secret by index" workflows/ci.yml "          token: \${{ secrets['CACHIX_AUTH_TOKEN'] }}"
expect fail "another workflow reads an environment-prefixed secret" workflows/ci.yml "          token: \${{ secrets.ENV_CACHIX_AUTH_TOKEN }}"
expect fail "all secrets as JSON" workflows/ci.yml "          all: \${{ toJSON(secrets) }}"
expect fail "a composite action reads one" actions/x/action.yml "        t: \${{ secrets.CACHIX_AUTH_TOKEN }}"
expect fail "nix-cache with a pull_request trigger" $NC $'on:\n  push:\n    branches: [main]\n  pull_request:\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache pushing from other branches" $NC $'on:\n  push:\n    branches: [main, develop]\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache on workflow_run" $NC $'on:\n  workflow_run:\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache with push but no branch filter" $NC $'on:\n  push:\njobs:\n  p:\n    environment: cachix'
expect pass "a commented-out secret" workflows/ci.yml "          # token: \${{ secrets.CACHIX_AUTH_TOKEN }}"
expect fail "a secret by index with spaces" workflows/ci.yml "          token: \${{ secrets [ 'CACHIX_AUTH_TOKEN' ] }}"
expect fail "all secrets as JSON with spaces" workflows/ci.yml "          all: \${{ toJSON ( secrets ) }}"
expect pass "an environment that only starts with cachix" workflows/ci.yml "$(job cachix-test)"
expect fail "nix-cache with a spaced event key" $NC $'on:\n  push:\n    branches: [main]\n  pull_request_target :\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache on a bare push" $NC $'on: push\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache on a push list" $NC $'on: [push]\njobs:\n  p:\n    environment: cachix'
expect fail "nix-cache pushing tags too" $NC $'on:\n  push:\n    branches: [main]\n    tags: [v*]\njobs:\n  p:\n    environment: cachix'
expect pass "nix-cache branches as a block list" $NC $'on:\n  push:\n    branches:\n      - main # only\n  workflow_dispatch:\njobs:\n  p:\n    environment: cachix'
unset RUN

OTHER=fedcba9876543210fedcba9876543210fedcba98

# expect_move <pass|fail> <description> <base content> <head content>: commits
# both versions of .github/workflows/a.yml and runs the moved-tag check on them.
expect_move() {
  local want=$1 desc=$2 base=$3 head=$4 dir got
  dir="$(mktemp -d)"
  mkdir -p "$dir/.github/workflows"
  (
    cd "$dir"
    git init -q
    printf '%s\n' "$base" > .github/workflows/a.yml
    git add -A && git -c user.name=t -c user.email=t@t commit -qm base
    printf '%s\n' "$head" > .github/workflows/a.yml
    git add -A && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m head
  )
  if (cd "$dir" && bash -eo pipefail -c "$MOVE_CHECK") > /dev/null 2>&1; then got=pass; else got=fail; fi
  rm -rf "$dir"
  report "$want" "$got" "$desc"
}

expect_move pass "unchanged pin" \
  "      - uses: actions/checkout@$SHA # v7.0.1" \
  "      - uses: actions/checkout@$SHA # v7.0.1"
expect_move pass "new SHA with a new version" \
  "      - uses: actions/checkout@$SHA # v7.0.1" \
  "      - uses: actions/checkout@$OTHER # v7.0.2"
expect_move pass "same version of another action" \
  "      - uses: foo/bar@$SHA # v1.0.0" \
  "$(printf '      - uses: foo/bar@%s # v1.0.0\n      - uses: foo/baz@%s # v1.0.0' "$SHA" "$OTHER")"
expect_move fail "new SHA under the same version" \
  "      - uses: actions/checkout@$SHA # v7.0.1" \
  "      - uses: actions/checkout@$OTHER # v7.0.1"
expect_move fail "quoted pin with a new SHA" \
  "      - uses: \"actions/checkout@$SHA\" # v7.0.1" \
  "      - uses: 'actions/checkout@$OTHER' # v7.0.1"
expect_move fail "new SHA under another case of the action name" \
  "      - uses: actions/checkout@$SHA # v7.0.1" \
  "      - uses: Actions/Checkout@$OTHER # v7.0.1"
expect_move fail "reusable workflow with a new SHA" \
  "    uses: org/repo/.github/workflows/x.yml@$SHA # v1.2.3" \
  "    uses: org/repo/.github/workflows/x.yml@$OTHER # v1.2.3"
expect_move fail "second use of the same version with a new SHA" \
  "      - uses: actions/checkout@$SHA # v7.0.1" \
  "$(printf '      - uses: actions/checkout@%s # v7.0.1\n      - uses: actions/checkout@%s # v7.0.1' "$SHA" "$OTHER")"
expect_move pass "version already on two SHAs in the base, untouched" \
  "$(printf '      - uses: actions/checkout@%s # v7.0.1\n      - uses: actions/checkout@%s # v7.0.1' "$SHA" "$OTHER")" \
  "$(printf '      - uses: actions/checkout@%s # v7.0.1\n      - uses: actions/checkout@%s # v7.0.1' "$SHA" "$OTHER")"
expect_move pass "version already on two SHAs in the base, collapsed to one" \
  "$(printf '      - uses: actions/checkout@%s # v7.0.1\n      - uses: actions/checkout@%s # v7.0.1' "$SHA" "$OTHER")" \
  "      - uses: actions/checkout@$SHA # v7.0.1"
expect_move pass "first pin, none in the base" \
  "on: push" \
  "      - uses: actions/checkout@$SHA # v7.0.1"

# Without a base commit the check can't compare, so it must fail rather than
# treat every pin as new.
dir="$(mktemp -d)"
mkdir -p "$dir/.github/workflows"
(
  cd "$dir"
  git init -q
  printf '%s\n' "      - uses: actions/checkout@$OTHER # v7.0.1" > .github/workflows/a.yml
  git add -A && git -c user.name=t -c user.email=t@t commit -qm head
)
if (cd "$dir" && bash -eo pipefail -c "$MOVE_CHECK") > /dev/null 2>&1; then got=pass; else got=fail; fi
rm -rf "$dir"
report fail "$got" "no base commit"

exit "$fail"
