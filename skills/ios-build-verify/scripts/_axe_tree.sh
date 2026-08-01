#!/usr/bin/env bash
# Sourced helper. Defines axe_describe_ui [--point x,y], which echoes the
# AXTree JSON for $UDID, retrying while the simulator's accessibility bridge is
# still coming up. Source _resolve_udid.sh (or otherwise set UDID) first.
#
# Why this exists: for several seconds after `simctl boot` returns, AXe cannot
# reach the bridge and fails with
#
#   Error: No translation object returned for simulator. This means you have
#   likely specified a point onscreen that is invalid or invisible due to a
#   fullscreen dialog
#
# on stderr with exit 1 and nothing on stdout. Neither clause is true: there is
# no dialog, and no point was specified. Measured on a cold `simctl boot` of an
# iPad Pro 13-inch (M5) on iOS 26.3, the bridge rejected 19 consecutive attempts
# before answering — roughly ten seconds.
#
# The damage was not the delay but the misattribution. Every call site discarded
# stderr and captured stdout, so a bridge that was merely not up yet arrived
# downstream as an EMPTY TREE, which the skill's own docs teach agents to read
# as modal gating ("Empty AXTree on launch = modal gating"). An agent following
# that advice goes hunting for a review prompt or permission alert that does not
# exist. Retrying here removes the ambiguity: past this function, an empty tree
# really is an empty tree.
#
# Errors other than the bridge-not-ready one are passed through untouched, with
# AXe's own stderr preserved, so genuine failures still surface immediately.
#
# The budget is generous because it costs nothing when the bridge is already up
# (the first attempt succeeds and the loop exits), and because a device that is
# not booted at all fails with a DIFFERENT message that passes straight through
# rather than burning the budget. Overridable:
#   AXE_TREE_READY_BUDGET_S=90 verify_screen_loaded.sh …

AXE_TREE_READY_BUDGET_S="${AXE_TREE_READY_BUDGET_S:-60}"

axe_describe_ui() {
  local err out rc deadline attempts=0
  err="$(mktemp -t axe_tree_err)"
  deadline=$(( SECONDS + AXE_TREE_READY_BUDGET_S ))

  while :; do
    # $? must be read inside the else branch: after `fi`, it carries the status
    # of the if STATEMENT (0 when no branch ran), not of the condition.
    if out=$(axe describe-ui "$@" --udid "$UDID" 2>"$err"); then
      rm -f "$err"
      printf '%s' "$out"
      return 0
    else
      rc=$?
    fi

    if [[ "$(cat "$err")" != *"No translation object returned"* ]]; then
      cat "$err" >&2
      rm -f "$err"
      return "$rc"
    fi

    if (( SECONDS >= deadline )); then
      echo "error: the simulator's accessibility bridge never answered (${attempts} attempts over ${AXE_TREE_READY_BUDGET_S}s). AXe reports 'No translation object returned for simulator', which despite its wording means the bridge is unreachable, not that a dialog is up. Confirm the device is booted ('xcrun simctl list devices booted'); raise AXE_TREE_READY_BUDGET_S if this machine boots slowly." >&2
      rm -f "$err"
      return "$rc"
    fi

    attempts=$(( attempts + 1 ))
    sleep 0.5
  done
}
