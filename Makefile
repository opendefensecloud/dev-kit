# dev-kit is the source of common.mk, so it includes its own copy directly. The
# self-update check skips repositories where common.mk is tracked by git, and
# DEV_KIT_CONFIGS resolves to nothing here because the shared configs live in
# this repository already.
DEV_KIT_VERSION := main
DEV_KIT_FORMATTING := on
include common.mk
# Every repository's CI runs what dev-kit ships, so nobody bypasses the ruleset.
REPO_ADMIN_BYPASS := false
REPO_REQUIRE_BRANCH_UP_TO_DATE := true
REPO_REQUIRE_LAST_PUSH_APPROVAL := true
REPO_STATUS_CHECKS := ["Check action pins", "Audit action pins", "lint", "shellcheck", "test-scripts", "test-setup-nix", "workflow-permissions"]
# dev-kit release bot: the only actor allowed to create release tags.
REPO_RELEASE_APP_ID := 6357856
