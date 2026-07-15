# Implementation prompt: make `run_tests.sh` fail loudly when a `--only-testing` filter matches zero tests

## Context

You are working in `~/Desktop/workspace/ios-build-verify` — the source repo for the `ios-build-verify` Claude Code skill, published at `https://github.com/vermont42/ios-build-verify`.

A July 2026 Conjugar session (round-2 code-review, step 1) lost time to a **silent zero-match test run**. The agent added three new Swift Testing suites (`GameBossTests`, `AppRouterTests`, `SymbolValidityTests`) and ran them via:

```bash
run_tests.sh --only-testing ConjugarTests/GameBoss \
             --only-testing ConjugarTests/AppRouter \
             --only-testing ConjugarTests/SymbolValidity
```

Every selector used the suite's **`@Suite("…")` display name** (`GameBoss`) instead of the Swift **type name** (`GameBossTests`). xcodebuild's `-only-testing` matches on the type name, so **all three filters matched nothing** — yet the run printed `Test Succeeded` and exited `0`. The agent read that as "all my new tests pass" and moved on. Only a follow-up run with the correct type-name selectors revealed that the earlier "passing" run had executed **zero tests**. (The tests were in fact fine — but the run that "proved" it had proved nothing.)

This is the same failure shape the skill already treats elsewhere as a first-class foot-gun: **a green result that actually validated nothing.** The stale-binary guard (`backlog/done/launch-app-stale-binary-guard-hardening.md`) exists for exactly this class of "the tool reported success but the thing you cared about didn't happen."

## The gap

`run_tests.sh` already *surfaces* the Swift Testing count line when tests run:

```bash
RUN_LINE=$(grep -aE 'Test run with [0-9]+ tests? in [0-9]+ suites?' build.log || true)
…
elif [[ -n "$RUN_LINE" ]]; then
  echo
  echo "$RUN_LINE"
fi
```

But this is **advisory only**: when the filter matches nothing, `RUN_LINE` is empty, the block prints nothing, and the script falls through to `exit "$RC"` with `RC == 0`. So the exact failure mode — a mistyped selector — produces **no output at all** and a **success exit code**. The agent has to *notice the absence* of a count line, which is precisely what no one does when the tool says success.

Why xcodebuild doesn't help here: a `-only-testing` selector that matches no test is **not an error** to xcodebuild — it runs the (empty) intersection and exits `0`. The only reliable evidence that real work happened is a **positive test count in the output**, and today nothing asserts on it.

Common ways to trip it (all produce a silent green run):

1. **Suite given as its `@Suite("…")` display name, not the Swift type name.** `struct GameBossTests` decorated `@Suite("GameBoss")` is selected as `…/GameBossTests`; `…/GameBoss` matches nothing. This is the incident above and the least obvious of the set — the display name is right there in the source and *looks* authoritative.
2. **Swift Testing method missing its trailing `()`** (already documented as a zero-run trap in consumer `CLAUDE.md`s, but not enforced by the runner).
3. **XCTest method written *with* `()`** (the inverse — XCTest selectors take no parens).
4. **A filesystem subdirectory in the path** (`ConjugarTests/Models/FooTests` — the `Target/Suite/method` path has no directory segment).
5. **A plain typo** in target, suite, or method (case-sensitive).

## Design principle to apply

**A filtered test run that executes zero tests is a failure until proven otherwise.** The whole point of `--only-testing` is to run a named subset; matching none of it means the caller's intent was not satisfied, regardless of xcodebuild's exit code. Convert the silent-green into a loud, specific, non-zero exit — and put the diagnosis (the five causes above) directly in the error, because the person who typed the wrong selector is exactly the person who needs the type-name-vs-display-name rule spelled out.

Scope the enforcement to the **filtered** case (`--only-testing` was passed). An unfiltered full-scheme run legitimately has its own count and shouldn't be second-guessed here; the incident and every realistic zero-match live in the filtered path.

## Changes to make

All changes are in `skills/ios-build-verify/scripts/run_tests.sh` unless noted. Anchor by snippet text, not line number (the file shifts). Keep the `set -euo pipefail` convention.

### 1. (HIGH) Record whether any filter was supplied

**Why.** The guard must only fire for filtered runs, and the error message should echo the offending filter(s) back.

**Implementation outline.** Add a `FILTERS=()` array before the arg-parse `while` loop, and populate it alongside the existing `XCB_CMD+=` in the `--only-testing` case:

```bash
    --only-testing)
      [[ $# -ge 2 ]] || { echo "error: --only-testing requires a value (e.g., AztecCalTests/ConverterTests/convert())." >&2; exit 2; }
      XCB_CMD+=( "-only-testing:$2" )
      FILTERS+=( "$2" )
      shift 2 ;;
```

### 2. (HIGH) After the run, fail when a filtered run matched zero tests

**Why.** This is the core fix.

**Implementation outline.** After `RC` is captured and `set -e` restored (and after — or folded into — the existing `build.log` summary block), add the guard. Detect a positive count from **either** reporter (a mixed target can run only Swift Testing *or* only XCTest, and the other reporter then prints a zero line):

```bash
# Zero-match guard. A mistyped -only-testing selector (a suite given as its
# @Suite("…") DISPLAY name instead of the Swift TYPE name; a Swift Testing
# method missing its trailing (); an XCTest method written WITH (); a stray
# filesystem subdir in the path) makes xcodebuild match nothing and still exit
# 0 with "Test Succeeded" — a green run that tested nothing. When a filter was
# supplied, require positive evidence that at least one test actually ran.
if [[ ${#FILTERS[@]} -gt 0 && "$RC" -eq 0 && -f build.log ]]; then
  SWIFT_RAN=$(grep -aE 'Test run with [1-9][0-9]* tests? in [0-9]+ suites?' build.log || true)
  XCTEST_RAN=$(grep -aE 'Executed [1-9][0-9]* tests?,' build.log || true)
  if [[ -z "$SWIFT_RAN" && -z "$XCTEST_RAN" ]]; then
    {
      echo
      echo "error: --only-testing matched ZERO tests, yet xcodebuild reported success."
      echo "  A filtered run that executes nothing is almost always a mistyped selector, not a pass."
      echo "  Filter(s) given: ${FILTERS[*]}"
      echo "  Check, in order:"
      echo "    - Suite = the Swift TYPE name (e.g. GameBossTests), NOT the @Suite(\"GameBoss\") display name."
      echo "    - Swift Testing methods END IN () — e.g. oirPresent(). XCTest methods take NO ()."
      echo "    - Path is Target/Suite/method — no filesystem subdirs (Models/, Utils/)."
      echo "    - Everything is spelled exactly (case-sensitive)."
      echo "  (If you deliberately targeted an all-.disabled suite, pass --allow-empty — see change 3.)"
    } >&2
    exit 9
  fi
fi
```

Notes:
- Gate on `RC -eq 0`: a genuine build/test failure already exits non-zero and should pass through unchanged (don't mask a real failure with the zero-match message).
- The `Executed [1-9]` XCTest pattern intentionally excludes `Executed 0 tests` (the line xcodebuild prints for the XCTest half when only Swift Testing ran, and vice-versa).
- Keep the existing `RUN_LINE` / `PARAM_LINES` summary print — it's still the right positive-path output and is unaffected.

**Exit code.** `9` is currently unused. The taxonomy in the repo `CLAUDE.md` and SKILL.md runs `2` = config/arg, `3` = sim not found, `4` = identifier/state, `5` = render timeout, `6` = read-back mismatch, `7` = state probe, `8` = tap-verify mismatch. Add `9 = filtered test run matched zero tests` to those lists.

### 3. (MEDIUM — decision required) Add an `--allow-empty` opt-out

**Why.** One legitimate zero-run exists: deliberately targeting a suite whose tests are all `.disabled(...)` (e.g. Conjugar's `CorpusFormsDumpTests`, a build-time corpus tool). Without an escape hatch, the guard would fail that intentional case. Mirror the sibling doc's `--require-fresh` opt-in pattern, but inverted (default = enforce, flag = allow), because the *safe* default here is to fail.

**Implementation outline.** Add `ALLOW_EMPTY=0`, a `--allow-empty)` case in the parse loop that sets it to `1`, document it in the `--help` heredoc, and extend the guard condition:

```bash
if [[ ${#FILTERS[@]} -gt 0 && "$RC" -eq 0 && "$ALLOW_EMPTY" -eq 0 && -f build.log ]]; then
```

(If the maintainer would rather keep the runner flag-free and instead let callers who *want* an empty run just… not use `--only-testing`, that's defensible too — but the `.disabled`-suite case has no other way to be named. Recommend adding the flag.)

### 4. (LOW) Teach the rule in `--help` and the docs

**Why.** The error message fires after the fact; stating the rule up front prevents the mistake. The type-name-vs-display-name distinction is currently **not** written down anywhere in the skill (only the trailing-`()` trap is).

**Implementation outline.**
- Extend the `--help` heredoc: after "Use the Swift Testing form Target/Suite/method()", add a line: `Suite is the Swift TYPE name (GameBossTests), not the @Suite("…") display name; a wrong selector runs zero tests and now exits 9.`
- SKILL.md `run_tests.sh` section: add a sentence with the same rule and the `9` exit code.
- Repo `CLAUDE.md`: add one bullet to the gotchas/friction list — "A `--only-testing` selector that matches nothing (display name used for the suite, missing/extra `()`, subdir in the path) now exits `9` instead of silently passing. Suite = Swift type name."

## What NOT to change

- Don't enforce on the **unfiltered** full-scheme run — only when `--only-testing` was passed. A zero-test full run is a different (rarer, more ambiguous) condition and out of scope.
- Don't gate on `RC != 0` — let genuine xcodebuild failures surface with their own code.
- Don't drop or weaken the existing `RUN_LINE` / parameterized-summary output; change 2 is additive.
- Don't try to make xcodebuild itself error on an empty selector (it won't, and there's no flag for it) — detection must be output-based.

## Test plan (run from a real iOS project configured for the skill, e.g. Conjugar or Konjugieren)

Use a project with a known Swift Testing suite whose type name differs from its `@Suite` display name (Conjugar's `GameBossTests` / `@Suite("GameBoss")` is ideal).

1. Full run: `run_tests.sh` ⇒ exits `0`, prints the `Test run with N tests` line (unchanged).
2. Correct filter: `run_tests.sh --only-testing ConjugarTests/GameBossTests` ⇒ exits `0`, count line shows N≥1.
3. **Display-name filter (the incident):** `run_tests.sh --only-testing ConjugarTests/GameBoss` ⇒ exits `9`, message names the display-name-vs-type-name cause and echoes the filter.
4. Missing `()` on a Swift Testing method: `run_tests.sh --only-testing ConjugarTests/GameBossTests/summitTriggersBossIntro` ⇒ exits `9`.
5. Genuinely failing test (temporarily break one) with a correct selector ⇒ exits with xcodebuild's non-zero `RC`, **not** `9` (guard doesn't mask real failures).
6. `--allow-empty` on a display-name filter ⇒ exits `0` (opt-out works); and on an all-`.disabled` suite (`CorpusFormsDumpTests`) ⇒ exits `0`.
7. `bash -n scripts/run_tests.sh` ⇒ clean.

## Versioning

Behavior-affecting change to a shipped script → patch bump `0.3.1` → `0.3.2` in `.claude-plugin/plugin.json`, with a one-line CHANGELOG/README note: "run_tests.sh now exits 9 when a `--only-testing` filter matches zero tests (was a silent pass); `--allow-empty` opts out." Move this file to `backlog/done/` when landed.

## How this surfaced

Conjugar round-2 code review, step-1 implementation (July 15, 2026). Claude Opus 4.8, adding `GameBossTests` / `AppRouterTests` / `SymbolValidityTests`, ran them with `--only-testing` selectors built from the `@Suite("…")` display names, got `Test Succeeded`, and reported the new tests passing — before realizing the run had executed zero tests. The correct type-name selectors then showed all 27 tests genuinely passing. Documented in that project's `docs/blog_notes.md` ("Round-2 review, step 1") and its `CLAUDE.md` testing section (the type-name rule was added there as project memory).

## Affected versions

Verified affected: skill version `0.3.1`, `skills/ios-build-verify/scripts/run_tests.sh`. Likely affected: every version since `--only-testing` was added — the script has never asserted on a positive test count.

## Severity

**Medium.** No wrong artifact ships and the workaround (spell the selector correctly) is trivial once known — but the failure is *actively misleading*: it reports success for work that never ran, so an agent (or a human in a tight loop) can believe a suite is green when it has never executed. The cost is misplaced confidence, which is worse than a loud failure. Enforcement is cheap (two greps on a file already captured) and additive.
