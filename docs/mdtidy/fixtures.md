# Rule fixture format

Rule fixtures are the executable specification for Markdown::Tidy checks and
corrections. Each case keeps its Markdown, configuration, expected output, and
expected diagnostics in separate files so the input remains ordinary Markdown.
The test harness discovers cases directly; contributors do not edit a fixture
manifest or generated test file.

This document specifies the version 1 fixture format. `t/03_fixtures.t` copies
each fixture group to a temporary directory, executes cases through the public
API, and compares the resulting directory with the checked-in expectations.
Failures show filenames and unified diffs. `t/02_fixture_runner.t` tests failure
reporting, continuation, and expected exceptions.

## Case files

Put rule cases below `t/fixtures/rules/`. Subdirectories may group related
cases. A basename starts with the primary rule ID, an underscore, and a short
ASCII description:

```text
t/fixtures/rules/01_whitespace/MD009_trailing_spaces.md
t/fixtures/rules/01_whitespace/MD009_trailing_spaces.md.expected
t/fixtures/rules/01_whitespace/MD009_trailing_spaces.md.options
t/fixtures/rules/01_whitespace/MD009_trailing_spaces.md.diagnostics.json
```

The basename must match `MD[0-9]{3}_[A-Za-z0-9][A-Za-z0-9_-]*.md`. Use an
additional rule ID in the description for an interaction case, for example
`MD007_MD030_nested_list.md`; the first ID remains the primary rule. It must
exist in the discovered rule catalog. Project-specific rules use the same
convention, for example `MD301_missing_closer.md`, `MD302_invalid_utf8.md`,
and `MD303_missing_target.md`.

The input, `.options`, and `.expected` files are mandatory. A new case may omit
`.diagnostics.json`, which acts as an empty `{}` expectation: normal tests run
the case and report the unrecorded snapshot as a directory-comparison failure;
`FIXIT=1` creates it from actual results. No placeholder file is needed.
An exception case adds:

```text
t/fixtures/rules/01_whitespace/MD009_write_failure.md.exception
```

The harness rejects missing mandatory sidecars, invalid basenames, unknown
primary rules, and empty fixture groups.

The `.md` and `.md.expected` files are UTF-8 Markdown and may use LF, CRLF, or
CR, except MD302 invalid-byte cases, whose input and unchanged expected output
contain raw bytes that deliberately fail UTF-8 validation.
They are read as content, never interpreted as paths. Their complete byte
content is significant, including line endings, trailing spaces, and the
presence or absence of a final newline. Keep I/O failures in API tests; MD302
fixtures cover invalid input bytes.

The `.options`, `.diagnostics.json`, and `.exception` files use UTF-8 without a
byte-order mark and LF line endings. Each ends with one LF.

## Options

The `.md.options` file uses the version 1 `.mdtidyrc` grammar. It contains
configuration options only, with no input paths, output options, profile
selection, or test-only directives. Isolate the primary rule explicitly:

```text
--config-version=1
--all=off
--MD009=fix
--MD009-br-spaces=2
```

The harness selects the options file as an explicit profile, bypassing `MDTIDY`,
the working-directory profile, the user's home profile, and system profiles. Use
`warn` or `error` for report-only cases, `fix` when testing correction, and
`off` for a disabled-rule case. Enable every participating rule explicitly in
an interaction case.

## Expected output

The `.md.expected` file is the complete output expected from `tidy`. Compare it
byte for byte with `Result->output` and, in destination tests, with the written
destination. Report-only and disabled cases repeat the input unchanged.

Normal test runs overwrite only temporary copies, leaving the checked-in
expectations unchanged. To regenerate expectations after a code change, run:

```sh
FIXIT=1 prove -l t/03_fixtures.t
git diff -- t/fixtures/rules/
```

`FIXIT` copies the actual results back to the fixture directories, including
`.expected`, `.diagnostics.json`, and any `.exception` sidecars. Review the diff
against the intended behavior, then run the tests again without `FIXIT`.

`TEST_FILTER` restricts a run to one fixture group, named by its directory
below `t/fixtures/rules/`; the trailing slash is optional. Combined with
`FIXIT`, it regenerates only that group, so pending cases in other groups keep
their checked-in expectations:

```sh
TEST_FILTER=01_whitespace/ prove -l t/03_fixtures.t
TEST_FILTER=01_whitespace/ FIXIT=1 prove -l t/03_fixtures.t
```

A filter that matches no group fails the run.

## Expected diagnostics

The `.md.diagnostics.json` file is a JSON object with exactly these keys:

```json
{
  "check": [],
  "tidy_before": [],
  "tidy_after": [],
  "result": {
    "is_valid": true,
    "has_warnings": false,
    "changed": false,
    "attempts": 1,
    "exhausted": false,
    "incomplete": false,
    "edit_log": [],
    "diff": ""
  }
}
```

`check` is the canonical projection of the diagnostic list returned by `check`.
`tidy_before` projects `tidy->diagnostics_before`, and `tidy_after` projects
`tidy->diagnostics`. This schema does not require the Perl API to expose mutable
hash references. An empty array explicitly expects no diagnostics. The harness
compares the serialized bytes, including array order and object member order.
Store snapshots using `JSON::PP->new->utf8->canonical->pretty`: sorted object
keys, its default indentation and spacing, and one final LF. The examples here
show the data shape; checked-in snapshots must use that canonical layout.

Each diagnostic object has exactly this shape:

```json
{
  "rule": "MD009",
  "line": 3,
  "column": 18,
  "policy": "fix",
  "message": "Trailing spaces.",
  "correction": {
    "status": "not-requested",
    "message": null
  }
}
```

`rule` is a canonical rule ID. For a physical-line location, `line` is a
positive one-based line number.
`column` is a positive one-based character column or `null` when the rule only
identifies a line. `policy` is `warn`, `error`, or `fix`; disabled rules produce
no diagnostic. `message` is the exact user-facing explanation without a source
filename or terminal newline.

Informational findings add the optional JSON boolean `informational: true`.
Their configured `policy` is unchanged, but they do not affect validity,
warning status or retries. They always use `not-requested` correction status.
Ordinary findings omit this member. The CLI hides info unless `--verbose` or
`-v` is set; API and fixture projections retain it.

MD302 invalid-byte diagnostics instead have `line` and `column` set to
`null` and add `byte_offset`, a zero-based integer identifying the first
invalid sequence. The schema also accepts decoded-document EOF boundaries
with no physical line: null line/column fields and `byte_offset` equal to the
snapshot byte length. Ordinary physical-line diagnostics do not add that member.

`correction.status` is one of:

- `not-requested` in `check` and `tidy_before`, both unchanged input snapshots;
- `not-permitted` in `tidy_after` for a `warn` or `error` policy;
- `unavailable` in `tidy_after` for a `fix` finding with a known explanation
  that safe automatic correction is unavailable; or
- `exhausted` in `tidy_after` for a remaining `fix` finding when the attempt
  budget is spent and no current unavailable-fix explanation is established.

`correction.message` is `null` except for `unavailable`, where it contains the
exact explanation of why automated fixing is not possible. Derive availability
from the current snapshot without attempting another edit or incrementing the
budget. `exhausted` does not claim that the rule lacks a safe fix; the Result's
flag explains why correction stopped.

Never retroactively annotate `tidy_before` as applied/unavailable or match its
historical coordinates to later edits. Successfully resolved findings disappear
from `tidy_after`; newly introduced or restored findings may appear there.
Applied changes belong in `result.edit_log`, including edits later undone.
An unavailable finding already present initially has `not-requested` before
and `unavailable` after. An oscillation can leave a nonempty edit log and a
remaining `exhausted` finding even when final bytes equal original bytes.
These independent snapshots require no original/final coordinate mapping.

Representative projection scenarios:

| Scenario | `tidy_before` | `tidy_after` | Applied history |
| --- | --- | --- | --- |
| Fixed | `not-requested` | Absent | Edit retained |
| Unavailable | `not-requested` | `unavailable` | No edit for finding |
| Introduced late | Absent | `exhausted` | Earlier edits retained |
| Undone | `not-requested` | `exhausted` | Both edits retained |

The last scenario may have `changed: false` and an empty diff while the history
is nonempty. Do not infer applied diagnostic statuses or successful validation
from those byte comparisons. A current known unavailable reason takes precedence
over `exhausted` for a residual fix finding.

The `result` object describes the first `tidy` call. Its eight members are
mandatory and follow `Markdown::Tidy::Result`. `attempts` is an integer from 1
through 10, or 0 for an MD302 stop. An incomplete result has `is_valid: false`,
`incomplete: true`, unchanged output, and no write even if MD302 is disabled.
Its only possible diagnostic is MD302. Do not run the second-tidy idempotence
check on incomplete cases. Diagnostic order is deterministic: rule execution
order, then physical line (boundary/null lines last), character column (null
last), boundary `byte_offset` where present, and message. Do not compare a
byte offset with a character column as if they had the same units.

The harness decodes JSON with a strict parser. Numbers must be JSON integers;
booleans must be JSON booleans. It rejects duplicate keys, unknown keys,
invalid enum values, and missing members rather than filling defaults.

## Change reporting

The `result` object is the exact `Result->as_hash` projection. Compare
`edit_log` and `diff` independently: history attributes changes to rules; the
diff describes final text. Both members are mandatory, including an empty
array/string when nothing changed. `edit_log` is a flat array in application
order, with one object per byte-changing edit:

```json
{
  "rule_id": "MD009",
  "revision": 0,
  "start_byte": 10,
  "end_byte": 12,
  "replacement": "",
  "reason": "trailing spaces"
}
```

Each object has exactly these six members, matching `Edit->as_hash`. JSON
replacement text is Unicode; encode it as UTF-8 when comparing replacement
bytes. Byte ranges are zero-based, half-open, and address the named revision
immediately before that edit. Original input is revision 0; each byte-changing
edit advances it by one. No-ops, view-only splits, and reanalysis add neither
history entries nor revisions. No edit batches or overlapping-proposal conflict
resolver exist. Later edits may revisit a region or the same current insertion
offset, provided their ranges address the current revision.

Replay the flat history sequentially from original bytes and require the exact
expected output. Reject stale revisions, invalid UTF-8 replacement bytes,
out-of-bounds ranges, and endpoints inside a code point. Keep edit history even
when a later edit undoes an earlier one. Do not infer rule attribution from diff
hunks. `reason` is exact user-readable Unicode text with useful context captured
when creating the edit, not a mandatory original/final coordinate mapping.

`diff` is the Unicode JSON representation of `Result->diff` bytes. Follow the
Result contract: fixed `--- original`/`+++ output` headers, no timestamps,
three context lines, deterministic alignment and hunk ranges, and standard
missing-final-newline markers. Diff source records split at LF only, retaining
CR as literal content; this is separate from Document's LF/CRLF/CR physical
lines. Diff control lines use LF. Empty identical inputs have no diff headers.

Cover earlier insertions/deletions shifting later fixes, multiple passes,
Unicode byte offsets, block splits/merges, empty ranges, EOF, and missing final
newlines. Include an edit later undone by another edit: its log remains
nonempty while the final diff is empty and `changed` is false. Exhaustion uses
the returned partial output. A check or incomplete MD302 result has an empty
log and diff; a fatal rollback returns no Result and publishes no applied edits.
Optional line/block context describes the revision at the moment of change;
report a known section or paragraph only when it can be recognized reliably.
Historical original/final position maps are not required. Stop after a traversal
whose final bytes equal its starting bytes, even if findings remain or edits
cancel each other. Such a result is not exhausted. Remaining fix findings use
their current unavailable reason or a no-progress explanation. Oscillation
across changing traversals still uses the ten-attempt budget; there is no
separate cycle detector or cycle-specific rollback.

## Expected exceptions

Use `.md.exception` only when an operation must throw instead of returning a
Result. An unavailable automatic correction is a normal diagnostic and does
not use this sidecar.

The exception file has a one-line operation header, one blank line, and the
expected message:

```text
operation: tidy

Stale edit revision for MD009: expected 1, received 0.
```

The operation is exactly `check` or `tidy`. The message must be nonempty and
may span multiple lines. The file's one required terminal LF is framing and is
not part of the expected message. Compare the remaining message exactly after
removing only a final Perl-added " at FILE line NUMBER." suffix from the actual
exception. Do not use substring or broad regular-expression matching.

For `operation: check`, all three diagnostic values and `result` in the JSON
file are `null`. For `operation: tidy`, `check` remains an array and is tested
normally; `tidy_before`, `tidy_after`, and `result` are `null`. These are the
only places where those JSON members may be `null`.

Keep `.md.expected` byte-identical to `.md` for an exception case. Run each
operation with a fresh formatter and source value. After the expected throw,
assert that the source is unchanged, an existing destination is unchanged, and
a previously absent destination was not created. The library accepts paths and
scalar references, including same-source/destination aliases, but no public
filehandles or I/O objects. CLI stdin is buffered as scalar content; CLI stdout
write failures belong in CLI tests and may leave already-emitted bytes.

## Harness behavior

The `t/03_fixtures.t` harness performs these steps:

1. Discover sorted group directories below `t/fixtures/rules/` and copy each
   with `Test::Dirs::temp_copy_ok`. Keep the temporary directory object alive
   until comparison completes.
1. Discover `.md` inputs recursively in the copy with `File::Find`, excluding
   `.md.targets` trees, and sort by relative pathname. Check each case's
   basename and mandatory sidecars inside its own subtest; a failure cannot
   abort the remaining cases or groups.
1. Resolve each options file without host profile discovery.
1. Construct fresh formatter instances and independent scalar sources for
   `check` and `tidy`.
   For MD303, copy the case and its dedicated local target tree to an isolated
   temporary directory and pass the Markdown input pathname instead of a scalar
   source. Preserve this pathname context when checking corrected output again;
   otherwise MD303 would skip the check. Keep support targets in a sibling
   `<case-basename>.md.targets/` directory, preserve their relative layout, and
   exclude support-tree Markdown files from fixture discovery. Compare sources
   and targets before and after the case to detect unintended writes. Use
   API tests for anonymous-source skipping,
   source/destination directory differences, symlinks, and filesystem access
   failures.
1. Overwrite the copied `.expected` with actual output and `.diagnostics.json`
   with the canonical check/tidy projections and Result metadata. Replay actual
   edits from original bytes and compare with actual output, independently of
   stored diagnostic history.
1. For a complete, non-exhausted normal case, tidy the actual output again.
   Require identical bytes, `changed` false, and the same final diagnostics.
   This is the idempotence check.
   Exhausted partial output has not converged and is not required to be
   idempotent. Repeat from the original input to verify deterministic output,
   diagnostics, history, and the ten-attempt bound instead.
1. For an exception case, run the selected operation, compare the normalized
   exception exactly, and verify the applicable source and destination
   preservation guarantees.
1. Pass the actual temporary directory first and the checked-in expectations
   second to `Test::Dirs::is_dir`, with verbose diffs. In normal runs this
   compares them; with `FIXIT=1` it copies actual results over the expectations.
   Per-case execution errors and invariant failures still fail the test run.

Cover violations, valid input, disabled rules, and applicable protected
contexts, plus variants for parameterized rules. Interaction cases supplement
isolated cases.

The release gate `xt/release/rule-coverage.t` checks catalog implementation
status and checks that fixture options enable every catalog rule. Behavioral
execution belongs to `t/03_fixtures.t`, where unavailable rules fail rather than
skip. Run both source tests and the release gate
explicitly with `prove -lv xt/release/rule-coverage.t`, including in a clean
unpacked distribution. The catalog's implementation-status metadata is
documented in the Rules and Rule POD.

MD304 cases select `--MD304=error` and `--MD304-schema=yaml` or
`--MD304-schema=skill`. The rule does not rewrite front matter, so expected
output is unchanged when no other fixer is enabled. Path-backed skill-schema
fixtures are isolated inside a `my-skill` subdirectory so `name: my-skill`
matches the source directory basename; cases without path backing (or
containing `_unknown_dir` in their case filename) cover unknown-directory
diagnostics.

MD305 cross-file cases use sibling `.md.targets/` trees to provide pathname
context and isolated Markdown targets. The harness preserves that context for
post-checks and verifies that targets remain unchanged. Fragment-only cases
can use scalar sources.

MD306 and MD307 have independent `languages` settings. MD306 validates selected
JSON/YAML fences without changing output. Its messages are
`Invalid JSON fenced code.` and `Invalid YAML fenced code.`. MD307 formats JSON;
successful formatting records a content-range Edit and its deterministic diff.
YAML and Perl formatting are unsupported. Configuration rejection tests belong
in rule-specific tests rather than fixture sidecars.

MD009 examines trailing ASCII spaces and tabs, including in code, front matter,
and whitespace-only lines. Interior tabs survive MD009, and the `br-spaces`
exception never accepts a tab-containing suffix. MD047 owns newline
normalization. Correction preserves fenced-code payloads, including
whitespace-only diff context records, and reports non-exempt suffixes there as
unavailable. Fence delimiters and ordinary prose can still be trimmed in the
same operation. Check-only output remains unchanged.

## Contributor workflow

1. Choose the primary rule and read its POD, the rule catalog, and applicable
   source/edit contracts in Document, Block, Edit, and Result POD.
1. Add the input, options, and expected-output files with a unique descriptive
   basename. Start with a minimal input that demonstrates one behavior; the
   diagnostic snapshot can be created later with `FIXIT=1`.
1. Isolate the rule in `.md.options`. Add other rules only when the case is
   explicitly testing an interaction.
1. Prepare the expected Markdown and diagnostic JSON from the intended contract,
   or regenerate existing expectations with `FIXIT=1` and review the diff.
   Include exact messages, locations, correction outcomes, and Result metadata.
1. Add `.md.exception` only for a specified thrown error. Keep unavailable
   fixes in the diagnostic JSON.
1. Run `prove -lr t`. Run `prove -lv t/03_fixtures.t` for detailed rule output.
   Run `prove -lv t/02_fixture_runner.t` after harness changes. A new
   behavior starts with a failing test before implementation. A new case
   without `.md.diagnostics.json` fails only with
   `Only in <tmp>: <case>.md.diagnostics.json`, which says nothing about
   behavior. Confirm the expected failure by running the case directly, for
   example
   `perl -Ilib script/mdtidy $(cat CASE.md.options) CASE.md`, then generate
   the snapshot with `FIXIT=1` after implementation.
1. Run `podchecker` for changed Perl files and `mdl` for changed documentation.
   Inspect every expectation change, including changes generated with `FIXIT`.

Fixtures and the harness must be included in the distribution. The same cases
must run from a clean unpacked release without sibling checkouts.

Rule behavior is tested entirely through declarative fixtures under
`t/fixtures/rules/`. Core library infrastructure, CLI execution, and
configuration tests remain in top-level `t/*.t` files. Keep shared API, CLI,
harness, and scheduler tests separate from fixture-based rule verification.
