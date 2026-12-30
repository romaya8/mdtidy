# Building and testing

This distribution builds with Module::Build::SysPath. `Build.PL` declares the
dependencies and `MANIFEST` lists the files in the release.

From a checkout, install the configure dependencies before asking cpanm to
resolve the remaining prerequisites.

```sh
cpanm 'Module::Build~0.4004' 'Module::Build::SysPath~0.20'
cpanm --installdeps .
```

Run the source tests, test the files selected for release, and build the
archive.

```sh
prove -lr t
perl Build.PL
./Build disttest
./Build dist
```

`./Build distmeta` generates `META.json` and `META.yml`. On a fresh checkout,
`perl Build.PL` can report those files as missing from the kit before they are
generated. After moving, adding, or removing files, update `MANIFEST` and
rerun `perl Build.PL`. The `./Build manifest` action adds missing entries
using `MANIFEST.SKIP` to exclude task records and local build files.

From a checkout or an unpacked archive, build, test, and install with the
following commands.

```sh
perl Build.PL
./Build
./Build test
./Build install
```

## Installed documentation

The installer places `script/mdtidy` in the Perl script directory and
installs `docs/mdtidy/` under the documentation directory configured by
`Sys::Path`. The skill is in `mdtidy/skills/mdtidy/` within that directory.
The documentation directory is independent of Module::Build's
`--install_base`.

From a built checkout or unpacked archive, stage the install and check the
locations and contents with the packaging test.

```sh
prove xt/author/staged-install.t
```

For manual inspection, run `./Build install --destdir=DIR`. The staged
`Markdown::Tidy::SPc` still reports the final documentation directory.
The installed skill's [README](skills/mdtidy/README.md) shows how to find it.

## Exercising source changes

To check UTF-8 while disabling other rules, run the source executable with
only the UTF-8 rule enabled.

```sh
perl -Ilib script/mdtidy --noprofile --all=off --MD302=error file.md
```

`--output FILE`, `--output -` and `--inplace` explicitly request tidying;
plain invocation checks only. Invalid bytes yield incomplete status 3 under
every MD302 policy and never produce formatted output.

Use `perl -Ilib script/mdtidy` when exercising source changes; the installed
command may still load an earlier library version.

Use `-v` or `--verbose` to inspect informational findings and per-input
correction iterations on stderr. A traversal with unchanged bytes stops
correction; only continuing changes can exhaust the ten-attempt budget.
Report-only checks assess unavailable fixes against original coordinates
without writing files or consuming correction iterations.

`t/03_fixtures.t` executes fixture cases through the public API. The release
coverage gate in `xt/release/rule-coverage.t` checks catalog implementation
status and checks that fixture options enable every catalog rule. The fixture
runner executes those cases without pending-rule skips and prints verbose
directory diffs for mismatches. Run the release gate explicitly with:

```sh
prove -lv xt/release/rule-coverage.t
```

`xt/author/emphasis-pandoc.t` generates lines of emphasis and list markers and
checks that MD036 and MD037 do not report a line that `pandoc` reads as a list
item or a thematic break. It also checks which lines directly before the
emphasis, such as a heading, make MD036 report it.
`xt/author/headings-pandoc.t` compares the headings found after every
combination of two lines, such as a list item and an HTML tag, with `pandoc`.
`xt/author/numbers-pandoc.t` does the same for lines that start with a number,
such as `1970. text`: `pandoc` decides whether they are list items or prose. All
three are skipped without `pandoc`.

`Markdown::Tidy::Document::line_kind` tells what a line is: paragraph text, a
heading, indented code, raw HTML and so on. Use it, or `is_literal_line`, in
rules instead of guessing from the line before.

When a rule misreads a construct, look for the same error in all rules: put
every kind of Markdown syntax inside the construct, run `mdtidy --noprofile`
with the rules that are off by default enabled, and judge each finding.

Match a link or tag pattern on the lines of
`Markdown::Tidy::Util::Span::masked_code_lines`, which keep all columns. Asking
`is_in_code_span` for the start of a match misses code that begins after it.

The distribution version comes from `lib/Markdown/Tidy.pm`. Runtime dependency
minimums include IO::Any 0.09, Moose 2.4000, and
Module::Loader 0.05. No Perl minimum is declared directly; dependencies may
require newer Perl versions. Tests must run without sibling checkouts.

Format Perl code by hand to match the surrounding code. The repository has no
perltidy profile, and perltidy with a personal profile reformats unchanged
code.

`Encode::decode` and `encode` with `FB_CROAK` empty their source variable on
success. Pass `FB_CROAK | Encode::LEAVE_SRC`, or a copy, when the source is
used afterwards or is an lvalue such as `substr`; otherwise the bytes vanish
without an error.

## Performance

Profile a slow input with `Devel::NYTProf`, writing the profile outside the
repository:

```sh
NYTPROF=file=/tmp/nytprof.out perl -d:NYTProf -Ilib script/mdtidy file.md
nytprofhtml -f /tmp/nytprof.out -o /tmp/nytprof-html
```

Rules ask about fences, protected regions and code spans once per line, so a
lookup that scans the whole document or all ranges makes checking
quadratic. Compute such data once per document revision with
`Markdown::Tidy::Document::_derived`, whose memo lives in the per-revision
views and is replaced by every edit and rollback. Answer range queries with
`Markdown::Tidy::Util::Span::overlaps` over sorted, disjoint ranges, or walk
`merge_ranges` output with a forward-moving index.

For MD034, MD037, and MD039, the span masks project sorted inline ranges onto
physical lines in a forward pass. Keep range arithmetic in bytes until the
projection and preserve character columns in the decoded text.

`t/02_complexity.t` guards this by comparing process CPU time on documents 16
times apart in size, where fence, protected-region and code-span counts grow
with length. It also exercises unmatched backticks in separate blocks and
masking one long multiline code span. Linear work grows about 16 times,
quadratic work about 256 times; the limit is 50. Measure with
`Time::HiRes::clock_gettime(CLOCK_PROCESS_CPUTIME_ID)`: `times` has 0.01 s
resolution, longer than the small run, so a ratio based on it only checks an
absolute limit. With a smaller size ratio, linear work dilutes a quadratic part
enough to stay under the limit. When you add a guard, confirm that it fails for
a deliberately quadratic version. Make that change in a copy of `lib` and run
`perl -I<copy>/lib t/02_complexity.t`, so the working tree stays intact.

Per-block data must not copy the document. Perl shares a string buffer by
copy-on-write at most 255 times; every further copy of that buffer allocates
the whole string again. When each Block held its own copy of the source, a
4000-paragraph file (183 KB, 8002 Blocks) needed 2.85 GB, and larger files ran
out of memory. All Blocks of one analysis therefore share one reference to the
snapshot.

`t/02_complexity.t` builds Documents of 500 and 2000 paragraphs in fresh perl
processes and compares how much each raises peak RSS (`VmHWM` in
`/proc/self/status`). Linear growth gives a ratio of about 4; the test fails
at a ratio of 8. Run a large-input reproduction under `ulimit -v`, so a
regression fails with `Out of memory` instead of exhausting the machine.

Files with many fixable violations remain slow, both to tidy and to check:
a report-only check also runs the fixers to find out which violations are
fixable. Every committed edit and every `can_replace` check reruns
`Markdown::Tidy::Role::Base::analyze` on the whole document. In a 4262-line
file with 300 fixable violations, `analyze` ran 903 times and took most of
the 50 seconds of a check. A file of the same size without fixable
violations checks in about a second. Analysing only the changed region would
remove this cost.
