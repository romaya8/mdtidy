# Agent Instructions

This Perl distribution uses Module::Build::SysPath through `Build.PL`.
Load the `perl-module-build-syspath` skill for packaging, distribution
testing, installed paths, and release preparation.

The main module owns the API POD. Edit the maintained sources to change
distribution documentation.

Run `prove -lr t` for source tests and `perl Build.PL` followed by
`./Build disttest` for distribution tests. After packaging changes, inspect
the archive from `./Build dist` and stage its installation. See the
[development guide](docs/mdtidy/development.md) for the manifest, installed
skill location, and verification commands.

For checking and auto-updating Markdown files with the installed `mdtidy`
command, see the [bundled skill](docs/mdtidy/skills/mdtidy/SKILL.md). When
changing code or rules, review and update both repository documentation and the
`mdtidy` skill to keep its command usage and rule guidance current. Inside
this repository, validate with `perl -Ilib script/mdtidy`: the installed
command may predate the source. Reproduce a suspected `mdtidy` defect with the
source before reporting or fixing it.

Name tests `t/NN_TEXT.t`, using 00–99 and underscores. Tests may share a
number: 00 covers basic smoke tests, 01 covers base classes, and 02 covers
other current infrastructure tests.

## Rule fixtures and FIXIT

Use `t/fixtures/rules/` for rule behavior tests. When adding a case, create its
`.md` input, `.md.options`, and `.md.expected` output from the intended
behavior. The `.md.diagnostics.json` snapshot may be absent for a new case.

Run `prove -l t/03_fixtures.t` and confirm the case fails for the expected
behavior before implementing the code. When a defect changes only diagnostics,
not output, `.expected` already matches; generate the snapshot before the fix
and confirm it records the wrong diagnostics. After implementation, agents may
use `FIXIT=1 prove -l t/03_fixtures.t` to populate diagnostic snapshots and
update minor missed or corrected expectations instead of generating sidecars
separately or editing them by hand. Review `git diff -- t/fixtures/rules/` to
verify every fixture change against the intended behavior, then rerun without
`FIXIT`. Keep genuine implementation defects visible; correct the code when the
diff shows incorrect behavior.

Use `TEST_FILTER=NN_group/` to run or regenerate a single fixture group, for
example `TEST_FILTER=02_headings/ FIXIT=1 prove -l t/03_fixtures.t`; prefer it
over a full-tree `FIXIT` run while other groups contain pending cases. Honor the
user's `FIXIT` setting in the fixture runner. With `Test::Dirs`, pass the
temporary actual-results directory first and the checked-in expectations second
to `is_dir`; `FIXIT=1` copies the first directory into the second. Read
[the fixture guide](docs/mdtidy/fixtures.md) for sidecar formats and harness
details.

Run commands from the repository root. A sandboxed agent shell whose working
directory is inside `t/fixtures/rules/` can leave untracked placeholder
directories such as `t/fixtures/rules/.claude/`. The harness treats them as
empty fixture groups and fails `fixture inputs discovered`. Report them to
the user rather than deleting them.
