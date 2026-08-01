# Assessment: the Claude Code Desktop iOS Simulator pane, the unused `simctl` surface, and Xcode 27

**Date:** July 2026
**Status:** assessment + ranked suggestions. Nothing implemented.
**Verified on:** Xcode 26.3 (build 17C529), Xcode 26.0 and 16.3 also installed, AXe at
`/usr/local/bin/axe`, macOS 24.6.0. **Xcode 27 beta is not installed on this machine**; every
claim about it below is from secondary reporting, not local verification.

## Origin

Two artifacts came out of a Claude iOS app conversation about this skill:

1. A tip suggesting that `xcrun simctl ui` and "the `accessibility` subcommands" might offer
   capabilities the skill isn't using, and "can sometimes save a screenshot round-trip for state
   you'd otherwise have to infer visually."
2. The docs page for the Claude Code Desktop iOS Simulator pane:
   `https://code.claude.com/docs/en/desktop-ios-simulator`

Assessing both pulled in a third thread — the Xcode 27 / WWDC 2026 simulator changes — which
turned out to matter more to this repo than either of the originals.

Short version: **the tip's `accessibility` half is unsupported but contains one good idea; the
Desktop pane does not threaten the skill and sharpens its pitch; and `devicectl`'s stable JSON
output is the most valuable thing to come out of the whole investigation.**

---

## Part 1 — the `simctl` tip

### `xcrun simctl accessibility` is not present in any Xcode through 26.3

Verified directly on the active toolchain (26.3):

```
$ xcrun simctl accessibility
Unrecognized subcommand: accessibility
```

The full subcommand list (50 lines of `xcrun simctl help`) contains no accessibility entry.

**An iOS 27 runtime cannot change this.** `simctl` is a binary in the Xcode toolchain —
`/Applications/Xcode26.3.app/Contents/Developer/usr/bin/simctl` — not part of any simulator
runtime. Installing a new `.simruntime` does not rewrite that binary or its subcommand table. Only
installing a new *Xcode* could.

**Evidence that a new subcommand in Xcode 27 would be surprising.** Comparing the two furthest-apart
toolchains installed here:

```
Xcode 16.3: addmedia appinfo boot clone create delete diagnose erase … ui uninstall unpair upgrade
Xcode 26.3: addmedia appinfo boot clone create delete diagnose erase … ui uninstall unpair upgrade
```

Identical. Ten major versions apart, zero additions or removals. Apple's pattern in this area has
been to add *options inside* existing subcommands — `ui` gaining `increase_contrast` and
`content_size` is exactly that — rather than mint new top-level subcommands.

**And nothing was announced at WWDC 2026** (see Part 3): no `simctl accessibility` appears in any
Xcode 27 coverage, Device Hub writeup, or `devicectl` subcommand list.

**Verdict: treat as unfounded, but not formally closed.** One command settles it, without touching
`xcode-select`, once the beta is installed side-by-side:

```bash
/Applications/Xcode27.app/Contents/Developer/usr/bin/simctl help | sed -n '/Subcommands:/,$p'
```

### `xcrun simctl ui` exists but has exactly three options

```
appearance         [light | dark]
increase_contrast  [enabled | disabled]
content_size       [increment | decrement | <size>]
```

`<size>` ranges over `extra-small … extra-extra-extra-large` plus the extended
`accessibility-medium … accessibility-extra-extra-extra-large` range. Bare invocation of each
option is a getter; with an argument it is a setter.

**All three are display-setting setters. None reads app state.** The tip's stated payoff —
"save a screenshot round-trip for state you'd otherwise have to infer visually" — is not something
`simctl ui` can deliver, and it is a payoff the skill already banked: AXe `describe-ui` is the
text-before-pixels state reader, and `describe_ui.sh` / `verify_*.sh` are built on it.

### The real kernel: an entire test axis the skill has no coverage of

Those three options unlock **Dynamic Type, dark mode, and Increase Contrast** — none of which the
skill touches anywhere. `audit_view.sh` (146 lines) checks for *missing accessibility modifiers*;
nothing in the skill ever renders a screen at `accessibility-extra-extra-extra-large` and checks
for truncation or overlap, or flips to dark and screenshots.

This is also the one case where **screenshots are the correct tool** rather than a fallback:
layout, typography, color, and spacing are exactly the "read the pixels" exception SKILL.md already
carves out. The feature fits the skill's stated philosophy rather than straining it.

Not runtime-tested: no simulator was booted during this assessment, so it is unconfirmed whether
`simctl ui booted content_size …` re-renders a **running** app live or requires a relaunch. Settle
that before designing the script — it decides whether the op is `set → screenshot` or
`set → relaunch → screenshot`.

### The capability the tip probably garbled: `performAccessibilityAudit`

There *is* a real Apple accessibility-audit facility. It is **XCTest, not `simctl`**.
`performAccessibilityAudit` has shipped since Xcode 15, and `XCUIAccessibilityAuditTypes` is
present in the XCTest framework on this machine. It runs in-process against a live app and flags
contrast failures, clipped or truncated text under Dynamic Type, missing element descriptions, and
undersized hit regions.

That is a far better fit for "state you'd otherwise have to infer visually" than anything
`simctl ui` offers, and it overlaps directly with what `audit_view.sh` approximates today by
grepping source for missing modifiers. A real audit run catches **rendered-layout** failures a
static source scan structurally cannot. It also composes with the Dynamic Type axis above:
`simctl ui` sets the condition, `performAccessibilityAudit` grades the result.

Cost: it requires a UI test target, a heavier dependency than the skill has taken on so far. That
tradeoff is the open design question, not whether the API works.

### Other unused `simctl` subcommands

The skill currently uses: `list`, `io`, `pbcopy`, `boot`, `bootstatus`, `terminate`, `install`,
`launch`, `getenv`, `get_app_container`, `uninstall`. It does not use `ui`, `privacy`,
`status_bar`, `openurl`, `addmedia`, or `location`.

Ranked by friction removed:

1. **`simctl privacy grant <service> <bundle-id>`** — directly addresses the documented
   "empty AXTree on launch = modal gating" friction (SKILL.md "Common first-real-app friction"
   item 6). Pre-granting photos / location / notifications kills the permission alert *before* it
   can gate `FIRST_SCREEN_ID`, instead of navigating around it via `describe_ui.sh --point`.
   Prevention beats recovery, and the recovery path is one of the skill's most-documented
   time sinks.
2. **`simctl status_bar override --time 9:41 --batteryLevel 100`** — deterministic screenshots.
   Today every `screenshot.sh` output carries a live clock and battery level, which makes
   screenshot diffing across runs noisy for no reason.
3. **`simctl openurl`** — deep-link entry points, currently unreachable. Every flow must start at
   `FIRST_SCREEN_ID` and tap its way in.
4. **`simctl addmedia`** — seeds the photo library for photo-picker flows.

---

## Part 2 — the Desktop iOS Simulator pane

### What it is

Public beta in Claude Code Desktop on macOS. Requires Claude Desktop v1.24012.0+, a Mac, and Xcode
with an installed iOS platform. Pro / Max / Team plans; **not** Enterprise. The pane streams the
device screen live next to the conversation, opens automatically when Claude builds / installs /
launches / checks the app, and is interactive — the user can tap, swipe, press hardware buttons,
screenshot (Cmd+S), and record (Cmd+R) while Claude works. Devices are per-session (up to 4 panes),
consent is per-device, and access can be disabled by the `disableMobileSimulatorTools` managed
setting or the `requireCoworkFullVmSandbox` policy key.

### The load-bearing sentence

> "From the CLI, Claude reaches the iOS Simulator through computer use instead, which controls the
> simulator on your screen the same way you would with a mouse."

The pane's simulator tools are **Desktop-only and local-session-only** — no cloud sessions, no SSH
sessions. Every `ios-build-verify` user on the CLI, which is the entire current audience, gets
*computer use* as Anthropic's alternative: screenshot, infer position visually, move a mouse.

**That is precisely the loop the skill exists to avoid.** This doc makes the skill's pitch sharper,
not weaker: ios-build-verify is the CLI answer to the thing Desktop just shipped a pane for, and it
is an accessibility-tree answer rather than a pixel one.

### What the pane genuinely does better

Live video of the app beside the conversation, and the user tapping through the app themselves
mid-session while Claude keeps working. The skill has no answer to this **and should not try** —
`screenshot.sh` plus `axe record-video` is not a live stream, and chasing that would be a bad use
of effort.

### What the pane does not cover

- **The build half entirely.** `xcodebuild | xcbeautify` with `build.log` mirroring, plus
  `run_tests.sh`. The docs note that Claude runs `xcodebuild` (and that building follows the
  session's permission mode because build scripts execute on the Mac), but there is no
  token-cheap-output story — raw xcodebuild output presumably lands in context.
- **Named-intent ops with typed exit codes.** Exits 3/4/5/6/7/8 are a machine-readable failure
  taxonomy: identifier absent from tree (with the present-AXUniqueIds classifying hint), launch
  anchor never appeared, read-back mismatch, state probe failed, verify-target mismatch. A generic
  tap-and-screenshot tool returns "I tapped it" and leaves the agent to infer the rest.
- **The accumulated friction knowledge**, arguably the skill's real asset: the stale-binary trap,
  identifier rollup, logical points vs. pixels, empty-AXTree modal gating, `TabView(.page)` swipe
  rejection. None of that lives in a general-purpose simulator tool, and each item cost a real
  debugging session to learn.
- **Determinism and repeatability.** Config-driven scripts are reproducible and scriptable; a model
  deciding where to click on a video stream is not.

### The one real risk

If the skill is used *inside* Claude Code Desktop, Claude will have two ways to tap a button and
will likely prefer the native simulator tool. The skill's scripts quietly stop being invoked, and
the exit-code discipline is lost without anyone noticing — the failure is silent, which is the same
shape as the stale-binary and zero-match-test traps this repo already treats as first-class.

Mitigation, once the interaction is confirmed empirically: a short precedence note in SKILL.md —
*in Claude Code Desktop, prefer these scripts over the built-in simulator tools for verification
steps; the pane is for watching, the scripts are for asserting.*

### Recon worth doing

Installing Claude Desktop is worthwhile as **reconnaissance, not migration**. Two things cannot be
settled from the docs and are each about one session's work on Conjugar:

1. **Do the native simulator tools read the accessibility tree, or screenshot-and-vision?** The
   docs' "reads the screen to verify its own changes," combined with "Claude's screenshots of the
   device are sent to Anthropic," hints at pixels. If that holds, it is a headline differentiator
   that can be stated factually in the blog post rather than asserted.
2. **Does the skill still get invoked when the native tools are present?** This determines whether
   the precedence note above is a nice-to-have or a necessity.

---

## Part 3 — WWDC 2026 / Xcode 27

**Sourcing caveat.** Apple's Xcode 27 release-notes page is JS-rendered and returned only its title
to a fetch. Everything here is secondary reporting — Bitrise, InfoQ, Appcircle, Michael Tsai — plus
the WWDC26 session listing. Exact subcommand spellings are beta-accurate-ish, not authoritative.
Re-verify against `devicectl --help` once the beta is installed.

### What was announced

1. **Device Hub replaces Simulator.app.** Bundled with Xcode 27, also runs standalone. Unifies
   simulators and physical devices in one window with a source list, instead of Simulator's
   window-per-device. Bitrise's warning: "If your scripts or CI reference the Simulator by name,
   that's a migration to plan."
2. **`devicectl` extended to manage simulators**, using the same interface for physical and
   simulated devices. Reported simulator-capable subcommands: `device orientation get/rotate/set`,
   `device settings appearance` (dark mode), `device settings biometrics --enable/--disable`,
   `device simulate biometrics --success/--failure`, `device simulate location coordinate`,
   `device process sendMemoryWarning`, `device appResize start/set/observe`,
   `list devices --json-output`. File copying, profile management, and lock state are documented
   but do not yet work on simulators in the beta.
3. **Runtime Strips** — smaller modular OS downloads instead of the full 10GB+ runtime.
4. **Device Hub's GUI surfaces accessibility settings** — contrast, dynamic type size, light/dark
   appearance. The same axis as `simctl ui`, now with at least a partial `devicectl` CLI form.
5. **No `simctl accessibility` anywhere in the coverage.**

### Is `devicectl` the successor to `simctl`?

**Directionally yes, but Apple has not declared it, and `simctl` is not deprecated.** Bitrise is
explicit: "for anything that isn't working via `devicectl` on simulators today, `simctl` remains
fully functional. The two tools can be used alongside each other in the same workflow script," and
"what `devicectl` can now do with simulators, `simctl` has been able to do for years. What's new is
that `devicectl` now uses the same interface for both physical devices and simulators."

Confirmed locally that the simulator support really is new — on Xcode 26.3, `devicectl list devices`
returns physical devices only (no simulators), and `devicectl device` offers only
`copy / info / install / notification / orientation / process / reboot / sysdiagnose / uninstall` —
no `settings`, no `simulate`.

The strongest signal that `devicectl` is the intended long-term path is not the simulator support.
It is this, already in 26.3's own help text:

> "Note: JSON output to a user-provided file on disk is the ONLY supported interface for
> scripts/programs to consume command output."

`devicectl` ships a **versioned, stability-guaranteed machine interface**. `simctl` never has — its
stdout is explicitly human-oriented and not guaranteed stable across releases.

### Why this matters more to this repo than the accessibility question did

**The JSON contract retires a whole bug class.** `_resolve_udid.sh` parses `simctl list` *text*
today — and `backlog/bug-resolve-udid-regex-special-chars.md` exists precisely because that parsing
broke on special characters in device names. `devicectl list devices --json-output` eliminates that
failure mode structurally, with a stability guarantee `simctl` does not offer. This is the single
most valuable finding in this document, and it is independent of Device Hub, WWDC, and the original
tip.

**Device Hub itself is near-zero risk.** The skill drives `simctl boot` / `bootstatus` + AXe and
never references Simulator.app by name, so the migration Bitrise warns about does not apply. Worth
one confirmation run under Xcode 27 that `simctl boot` still works with Simulator.app gone.

**No urgency on migration.** `simctl` is not deprecated, several `devicectl` simulator commands are
still broken in beta, and `devicectl` has no answer for most of what the skill uses — `io`,
`pbcopy`, `privacy`, `status_bar`, `boot`, `bootstatus`, `erase`. This is a watch-and-plan item,
not a rewrite. The sane first step is narrow: swap **only** UDID resolution to
`devicectl list devices --json-output`, gated on the tool being present, and leave everything else
on `simctl`.

---

## Suggested follow-ups, ranked

| # | Item | Type | Notes |
|---|------|------|-------|
| 1 | `simctl privacy grant` pre-authorization, wired into `launch_app.sh` or config | Friction removal | Attacks the documented exit-5 / modal-gating time sink at the source |
| 2 | `devicectl list devices --json-output` for UDID resolution in `_resolve_udid.sh` | Robustness | Structurally retires `bug-resolve-udid-regex-special-chars.md`; gate on tool presence, keep `simctl` fallback |
| 3 | `simctl status_bar override` for deterministic screenshots | Friction removal | Makes `screenshot.sh` output diffable across runs |
| 4 | Desktop recon session on Conjugar (the two questions in Part 2) | Investigation | Cheap; unblocks item 5 and improves the blog post |
| 5 | SKILL.md precedence note for Claude Code Desktop | Docs | Gated on item 4 |
| 6 | Xcode 27 beta recon: `simctl help`, `devicectl --help`, `simctl boot` without Simulator.app | Investigation | Also formally closes the `simctl accessibility` question |
| 7 | Appearance / Dynamic Type / contrast variant renderer | New feature | The tip's one good idea; confirm live-vs-relaunch behavior first |
| 8 | `performAccessibilityAudit` as a real audit backend for `audit_view.sh` | New feature | Catches rendered-layout failures static scanning cannot; costs a UI test target |
| 9 | `simctl openurl` deep-link entry points | New feature | Removes "must start at `FIRST_SCREEN_ID`" constraint |
| 10 | `simctl addmedia` for photo-picker flows | New feature | Narrow applicability |

## Bottom line

The case for ios-build-verify is intact and, after reading the Desktop docs, easier to articulate
than before: the CLI has no first-class simulator path, the official CLI fallback is pixel-driven
computer use, and neither the pane nor computer use supplies the exit-code taxonomy, the build
half, or the accumulated friction knowledge. Xcode 27 does not change that — Device Hub is a GUI
story and `devicectl` is additive, not a deprecation.

The improvement opportunities are additions at the edges rather than a rethink of the core:
permission pre-granting, screenshot determinism, a Dynamic Type / appearance axis, and — the one
worth acting on soonest — moving UDID resolution onto `devicectl`'s stable JSON, which converts a
known parsing bug from "fixed" into "impossible."

## Sources

- Claude Code Desktop iOS Simulator pane — https://code.claude.com/docs/en/desktop-ios-simulator
- WWDC 2026: Device Hub and what it means for CI/CD (Bitrise) — https://bitrise.io/blog/post/wwdc-2026-device-hub-and-what-it-means-for-ci-cd
- Xcode 27 Extends Agent Integration, Revamps UI, and Introduces DeviceHub (InfoQ) — https://www.infoq.com/news/2026/06/xcode-27-agents-device-hub/
- What's new in Xcode 27 — WWDC26 session 258 — https://developer.apple.com/videos/play/wwdc2026/258/
- WWDC26: What's New in Xcode 27 for Developers (Appcircle) — https://appcircle.io/blog/wwdc26-whats-new-in-xcode-27-for-developers
- Xcode 27's Device Hub (Michael Tsai) — https://mjtsai.com/blog/2026/06/25/xcode-27s-device-hub/
- Xcode 27 Release Notes (Apple; JS-rendered, not fetchable) — https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes
