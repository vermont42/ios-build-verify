#!/usr/bin/env bash
# Sourced helper. Sets UDID to the booted simulator matching TARGET_SIM
# (latest-runtime preferred when the same name exists under multiple runtimes).
# Exits 3 if no booted simulator matches; exits 2 if TARGET_SIM is unset.
#
# Why this exists: the verify-half scripts used to grab the first booted UDID
# (head -1), which silently picked the wrong sim when more than one was booted.
# Session 6's smoke pass discovered the trap live; Session 7 fixes it once.

[[ -n "${TARGET_SIM:-}" ]] || {
  echo "error: TARGET_SIM unset; source the per-project config first." >&2
  exit 2
}

_RESOLVE_UDID_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_RESOLVE_UDID_DIR/_sim_udid.sh"
# Every caller that resolves a UDID goes on to read the AXTree, so hand them the
# retry-aware reader in the same breath.
source "$_RESOLVE_UDID_DIR/_axe_tree.sh"
UDID=$(sim_udid_for "$TARGET_SIM" booted)

if [[ -z "$UDID" ]]; then
  echo "error: no booted simulator named '$TARGET_SIM'. Run launch_app.sh first, or check 'xcrun simctl list devices booted'." >&2
  if [[ -n "$(sim_udid_for "$TARGET_SIM" available)" ]]; then
    echo "hint: a device by that name exists but is not booted." >&2
  fi
  exit 3
fi
