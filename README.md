# Markdown-Tidy

`mdtidy` checks Markdown files against configurable rules and can fix
supported violations in place. It is meant as a drop-in checking replacement
for `mdl` (markdownlint) and adds safe automatic tidying: corrections edit only
the affected source ranges and leave the rest of the document unchanged.

```sh
mdtidy file.md               # report violations, change nothing
mdtidy --inplace file.md     # apply the configured fixes
mdtidy --MD040=fix --inplace file.md
```

Each rule has an `off`, `warn`, `error` or `fix` policy. `perldoc mdtidy`
describes the options, profiles and exit codes, and `perldoc Markdown::Tidy`
the Perl API. `perldoc Markdown::Tidy::Rules` lists the rules.

## Installation

From a checkout, install the configure dependencies first, then the rest of
the prerequisites, and build:

```sh
cpanm 'Module::Build~0.4004' 'Module::Build::SysPath~0.20'
cpanm --installdeps .
perl Build.PL
./Build
./Build test
./Build install
```

The [development guide](docs/mdtidy/development.md) covers tests, packaging
and the installed documentation.

## Agent skill

The distribution ships an agent skill for checking and tidying Markdown with
`mdtidy`; its [README](docs/mdtidy/skills/mdtidy/README.md) shows where it is
installed.

## Author and license

Written by Romaya. Contributors: Jozef Kutej (code, patches, bug reports,
questions and suggestions).

MIT. See the `LICENSE` file of the distribution.
