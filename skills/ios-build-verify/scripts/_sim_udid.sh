#!/usr/bin/env bash
# Sourced helper. Defines sim_udid_for <device-name> [booted|available], which
# echoes the UDID of the simulator whose name matches <device-name>, or nothing
# when nothing matches. Always returns 0 — callers test for an empty result.
#
# Matching is LITERAL, not regex. Device names routinely contain regex
# metacharacters: every iPad and every recent iPhone Pro carries a parenthesized
# chip suffix ("iPad Pro 13-inch (M5)", "iPad Air 11-inch (M3)"). Interpolating
# such a name into `grep -E`, as this resolution used to, parses "(M5)" as a
# capture group, so the pattern matches nothing and the caller reports the
# device as missing. The failure is doubly confusing because `build_app.sh`
# keeps working — `xcodebuild -destination name=...` compares literally — so the
# build succeeds against the very device the launcher then cannot find. Hit on
# Conjuguer, 2026-08-01, where it blocked the entire verify half on iPad.
#
# The name must be followed by " (", the start of the UDID column, so that a
# name which is a strict prefix of another does not match it ("iPhone 17" must
# not resolve "iPhone 17 Pro"). simctl lists runtimes in ascending order, so
# `tail -1` prefers the newest runtime when one name exists under several.

sim_udid_for() {
  local name="$1" scope="${2:-booted}" out
  out=$(xcrun simctl list devices "$scope" 2>/dev/null \
    | awk -v name="$name" '
        { line = $0
          sub(/^[[:space:]]+/, "", line)
          if (substr(line, 1, length(name)) != name) {
            next
          }
          if (substr(line, length(name) + 1, 2) != " (") {
            next
          }
          rest = substr(line, length(name) + 3)
          end = index(rest, ")")
          if (end < 2) {
            next
          }
          udid = substr(rest, 1, end - 1)
          if (udid ~ /^[0-9A-Fa-f-]{36}$/) {
            print udid
          }
        }' \
    | tail -1) || true
  printf '%s' "$out"
}
