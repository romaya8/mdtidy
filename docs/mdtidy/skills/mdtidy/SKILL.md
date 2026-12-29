---
name: mdtidy
description: >-
  Use when checking or auto-formatting Markdown files with mdtidy, configuring
  rule policies, or resolving formatting violations. Not for general prose
  drafting, agent writing guidelines, or Markdown-to-HTML conversion.
---

# Markdown Tidy (mdtidy)

`mdtidy` is a Markdown checker and configurable formatter designed as a drop-in
replacement for `mdl` (markdownlint). It checks documents against standard rules
(`MD001`–`MD047`) and repository extensions (`MD301`–`MD308`), while adding
safe, automated in-place file tidying via `--inplace`.

## Core Procedure: Tidy First, Fix the Rest

When permitted to modify Markdown files, use the in-place workflow to apply all
automated fixes in one run and surface only violations that require human or
agent judgment:

1. Auto-tidy in place:

   ```bash
   mdtidy --inplace file.md
   # Or multiple files / globs:
   mdtidy --inplace docs/*.md
   ```

   `--inplace` applies safe corrections for active rules with `fix` policy
   (default: `MD009`, `MD012`, `MD013`, `MD019`, `MD021`, `MD029`, `MD047`,
   `MD301`).
   It atomically replaces modified regular files without creating backup files,
   writes through symlinks to the file they resolve to (the symlink stays),
   leaves unchanged files untouched, and reports remaining unfixable violations
   to `stderr` with exit code `1` (or `0` when clean).

   A missing input or dangling input symlink emits one stderr line such as
   `missing.md: No such file or directory` and sets exit status `3`.
   Other inputs can still be updated in the same run. A dangling input link
   is skipped without creating its target.

   MD009 preserves trailing whitespace inside fenced-code payloads because it
   may be significant, such as a diff's blank context record. Remaining MD009
   findings there are unavailable corrections and keep exit code `1`; do not
   delete significant payload whitespace just to clear them. Prose and fence
   delimiter lines can still be trimmed. Other rules may edit fenced content,
   so use protected regions below when the entire block must remain verbatim.

1. Report-only check (no file modifications):

   ```bash
   mdtidy file.md
   ```

   Plain `mdtidy file.md` prints diagnostics to `stderr` without writing to
   disk. It exits `0` when clean, `1` when violations are found under `error`
   or `fix` policies, `2` on usage or configuration errors, and `3` on
   operational errors such as missing inputs or invalid UTF-8.

1. Inspect changes:

   Review applied modifications using version control diff (e.g. `git diff`)
   to verify formatting before proceeding.

## Preserve Imported or Generated Content

When content must remain verbatim, enclose it in top-level marker lines before
tidying. Keep any immutable app-managed block, including its own markers,
entirely inside this wrapper; add nothing within that block.

```markdown
<!-- prettier-ignore-start -->

Imported ticket text or generated Markdown stays byte-identical.

<!-- prettier-ignore-end -->
```

Markers and enclosed bytes are exempt from ordinary checks and fixes in every
mode. Keep a blank line before each marker when the file is also formatted by
Prettier. mdtidy accepts up to three leading spaces and trailing spaces/tabs;
markers in existing fences, list/quote continuations, indented code and initial
YAML front matter are plain content. Do not substitute a code fence for this
wrapper: whitespace rules can still modify fenced code.

For custom literal markers, configure both spellings on the CLI or in a profile:

```text
--protect-start='<!-- imported:start -->'
--protect-end='<!-- imported:end -->'
```

Run the usual tidy/diff/check procedure and verify the enclosed bytes remain
unchanged. MD308 reports malformed markers. Repair the pairing manually:
nested starts increase nesting depth; an unmatched outer start protects to
EOF; a stray end protects its own line. Disabling MD308 suppresses errors
without disabling protection. MD302 still validates all input bytes as UTF-8.

For full matching, anchor and boundary semantics, read `perldoc Markdown::Tidy`
under **PROTECTED REGIONS**. If installed help lacks `protect-start`, it may
predate the feature; use a current installation before relying on preservation.
In a source checkout, inspect `lib/Markdown/Tidy.pm` and run the source command
`perl -Ilib script/mdtidy` with the same arguments for local verification.

## Diagnosing Check Failures

Diagnostics follow the format:

```text
<file>:<line>:<col>: <MDXXX> <policy>: <message>
  Automated fix is not possible: <reason>
```

For retained long code or links, or to inspect correction progress, run:

```bash
mdtidy -v file.md
mdtidy --verbose --inplace file.md
```

Verbose output goes to `stderr`: `info` findings explain indivisible MD013 code
and links, and correction output lists each numbered iteration and its total.
These info findings do not cause a failing exit status. Report-only checks use
zero correction iterations. Tidying stops when a traversal makes no net change;
continuing changes are limited to ten attempts. Other unavailable fixes remain
violations, with explanations in report-only and correction modes.

Some unavailable fixes need an author decision rather than a formatting change:

- `MD018` on a single-hash `#text` line after a blank line, heading, list item,
  or fence: decide whether it is a tag or a heading. Add a space for a heading;
  otherwise rephrase the line or escape the hash (`\#text`).
- `MD004` on a list whose marker differs from the previous list after a blank
  line: unifying the marker would merge both lists. Keep them separate with an
  intervening paragraph or comment, or remove the blank line to merge them.
- `MD034` reports bare URLs in prose. It exempts recognized inline code
  and link destinations, including links with multiline labels. Repair genuine
  bare URLs manually. For exemptions and policy options, run
  `perldoc Markdown::Tidy::Rule::MD034`.

For actionable findings:

1. Look up the failing rule's documentation using `perldoc` to see its
   rationale, parameters, exceptions, and repair boundaries:

   ```bash
   perldoc Markdown::Tidy::Rule::MD013
   perldoc Markdown::Tidy::Rule::MD040
   ```

1. Inspect active rules and parameters across the catalog:

   ```bash
   mdtidy --list-rules
   ```

   View effective canonical JSON configuration:

   ```bash
   mdtidy --dump-config
   ```

   Check the installed distribution version:

   ```bash
   mdtidy --version
   ```

1. Consult CLI and configuration references:

   ```bash
   perldoc mdtidy
   perldoc Markdown::Tidy::Config
   ```

## Configuration Options

Configure policies and parameters on the command line or in a profile file:

### Rule Policies

Each rule has an `off`, `warn`, `error`, or `fix` policy:

- `--MDXXX=POLICY`: Set policy for a specific rule (e.g. `--MD040=fix`,
  `--MD029=warn`, `--MD013=off`).
- `--all=POLICY`: Set global baseline policy for all discovered rules,
  typically used to isolate specific checks:

  ```bash
  mdtidy --noprofile --all=off --MD009=error --MD047=error file.md
  ```

### Rule Parameters

Set typed parameters using `--MDXXX-<parameter>=<value>`:

- `MD013` (line length):

  ```bash
  mdtidy --MD013-line-length=100 --inplace file.md
  ```

  MD013 wraps prose around a verified multiline code span in a paragraph,
  quote or list item. The span keeps its bytes, including its line breaks;
  lines break only outside it. A row that is overlong inside the span stays
  unavailable: shortening or rebreaking the code text is an author decision.
  MD013 leaves a list group intact if a span crosses a parsed item boundary,
  for example at a continuation beginning with a bullet or `1.` marker, or
  if unsupported syntax such as a bare pipe occurs outside the span. A pipe
  inside a multiline span also keeps its paragraph or item, because GitHub
  Flavored Markdown may read the rows as a table. Use report-only output to
  see which lines have an unavailable fix.

  MD013 can wrap a later list-item paragraph immediately followed by a
  less-indented sibling item when list context is established and both parts
  pass its safety checks. When plain list prose is under-indented, run
  `mdtidy --inplace file.md` before editing the indentation yourself. MD013
  repairs the continuation during wrapping, using a valid width already in
  the item, a compatible following sibling's width, or the column where the
  item's text starts. For example, a final `1.` item whose only continuation
  has two leading spaces gets three.
  MD013 keeps a lone `=` in place when moving it could turn a paragraph
  into a Setext heading. Consult `perldoc Markdown::Tidy::Rule::MD013` for
  unavailable wraps. A new continuation in an item without one uses the
  width its siblings in the same list group agree on, when it fits the
  item's marker, and otherwise aligns with the item's text: two spaces for
  `- Text`, three for `1. Text`. `MD007-indent` does not affect it.

  Inside a list item, MD013 wraps a continuation line such as `2009. more text`
  as prose, because only a list starting with 1 can interrupt a paragraph. The
  line must be indented at least to the item's text. A line starting with `1.`
  is a nested list.

- `MD005` and `MD006` (list indentation). A blank line can precede a nested
  list. For a standard `1. Item` parent, indent a child bullet by three spaces.
  For a `- Item` parent, indent a child ordered item by two spaces. Both checks
  use the resulting nesting level. The same applies inside a blockquote, counted
  after the `>` and one space. `MD027` (spaces after `>`) ignores the
  indentation of lines inside an open list item.

- `MD029` (ordered list prefix):

  ```bash
  mdtidy --MD029-style=ordered file.md
  ```

  MD029 defaults to `fix` and style `one` (each marker uses the number 1).
  In ordered style, a blank-separated bullet list between sibling ordered
  lists separates their numbering, including inside a parent list.
  Use `--inplace` to repair equal-width digits in verified later items of a
  plain flat list that starts at 1. Check the edit cutoff below before
  expecting a repair. A list starting at another number keeps every marker
  and still reports mismatches.

  MD029 skips proven paragraph continuations beginning with a number other
  than 1 and either `.` or `)`. A plain `- Text` bullet has a two-space
  content indent. A continuation starting with three spaces and
  `1978) more text` has one extra space, and MD029 treats it as prose in
  the supported document prefix. MD029 can still recognize numeric prose
  in a following blank-separated root paragraph. A `1)` marker can then
  interrupt that paragraph and start an ordered list. MD029 reports genuine
  numbering violations in that list, and **the extra space in the earlier
  bullet continuation makes those corrections unavailable**. The cutoff
  applies to all later lists. After a fence, numeric prose can get an MD029
  finding because the scan has stopped. Only a numeric continuation has this
  cutoff: plain prose up to three spaces past a bullet's content column keeps
  later corrections available.

  To inspect MD029 findings and correction availability without editing,
  run `mdtidy --noprofile --all=off --MD029=fix file.md`.

  Ordinary root prose, flat list-item text, and aligned item continuations
  can contain less-than signs in recognized same-line code spans. Each span
  must start before any potential link delimiter (`](` or `][`) in the same
  paragraph, including on earlier lines. Other less-than signs stop
  verification. A line beginning with a link can continue established root
  prose or an uninterrupted ordered-item paragraph at the item's exact
  content column. Verification can also pass a plain flat bullet list followed
  by a column-zero ATX heading or blank-separated prose. A blank line between a
  column-zero ordered list and a column-zero bullet list, in either order,
  ends one list and starts the next, so later lists stay repairable. Without
  that blank line, or when consecutive bullet blocks use different markers,
  the scan stops.

  Fences, raw HTML, front matter, nested lists, lazy continuations, and
  bracket-leading block starts such as blank-separated link definitions stop
  the scan for the rest of the document. Unsupported child syntax also
  invalidates the pending ordered run.
  Run `perldoc Markdown::Tidy::Rule::MD029` for the full boundaries. To keep
  MD029 report-only during tidying, use `--MD029=error --inplace` or
  `--MD029=warn --inplace`.

### Configuration Profiles

- Automatic discovery: `mdtidy` searches parent directories for `.mdtidyrc`.
- Explicit profile: `--profile team.mdtidyrc`
- Disable discovery: `--noprofile`
- Inspect selected profile: `--dump-profile`

## Extended Rules (MD301–MD308)

Beyond standard `mdl` rules, `mdtidy` includes project extensions:

| Rule | Default | Description |
| --- | --- | --- |
| `MD301` | `fix` | Missing closing code fence |
| `MD302` | `error` | Strict UTF-8 input validation gate |
| `MD303` | `error` | Missing referenced local file or image destination |
| `MD304` | `off` | YAML front matter & Agent Skill metadata schema |
| `MD305` | `off` | Local heading anchor verification |
| `MD306` | `off` | JSON and YAML fenced code syntax validation |
| `MD307` | `off` | Fenced JSON code canonical formatting |
| `MD308` | `error` | Malformed protected-region markers |

Enable opt-in rules as needed:

- Skill front matter validation: `--MD304=error --MD304-schema=skill`
- Local heading anchor check: `--MD305=error`
- Fenced code block syntax: `--MD306=error --MD306-languages=json,yaml`
- Fenced JSON code formatting: `--MD307=fix --MD307-languages=json --inplace`

## Comparing With `mdl`

`mdtidy` enables `MD040` and `MD041` by default. The default `mdl` style
excludes both rules, so plain `mdl FILE` never reports them. Compare
diagnostics with all rules enabled:

```bash
mdl -s all FILE
# mdl treats front matter as body text unless told otherwise:
mdl -s all -i FILE
```

`MD032` differs on purpose: `mdl` reports a line such as `2009. more text` in
the middle of a paragraph as a list without blank lines, `mdtidy` does not. Only
a list starting with 1 can interrupt a paragraph, and adding the blank line
would turn the sentence into a list.
`mdl` also takes a thematic break written `* * *` or `- - -` for a list item.
`mdtidy` does not: only a list directly before or after it is reported.

## Skill File (SKILL.md) Tip

Rule `MD041` (`first-line-h1`) checks that the first line is an H1 heading or
that front matter contains a matching `title:`. After YAML front matter, the
first non-blank body line counts as the first line. An Agent Skill with
`name:`/`description:` front matter followed by `# Title` passes without extra
configuration. Use `MD304` to validate the front matter itself.

For a skill body that starts without an H1, accept `name:` as the title or
disable the rule:

```bash
mdtidy --MD041-front-matter-title='^\s*(?:title|name)\s*[:=]' SKILL.md
# Or disable MD041 for skill checks:
mdtidy --MD041=off SKILL.md
```
