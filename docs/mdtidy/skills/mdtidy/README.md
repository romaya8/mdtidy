# Markdown Tidy (`mdtidy`) Skill

The `mdtidy` skill provides guidance for checking and automatically reformatting
Markdown files using the installed `mdtidy` tool.

## Find the installed skill

The Markdown-Tidy installer ships this directory under
`mdtidy/skills/mdtidy/` in its system documentation directory. With the
same Perl used for installation, print the full path to `SKILL.md`.

```sh
perl -MMarkdown::Tidy::SPc -E 'say Markdown::Tidy::SPc->docdir . "/mdtidy/skills/mdtidy/SKILL.md"'
```

Use the whole skill directory when making it available to an agent, so the
README and changelog stay alongside `SKILL.md`.

## Purpose and Scope

`mdtidy` is a command-line utility and library designed as a drop-in checking
replacement for `mdl` (markdownlint). While standard linters only report syntax
and formatting violations, `mdtidy` adds safe, automated in-place tidying
(`--inplace`) that repairs supported violations atomically without altering
unaffected files or losing content.

This skill equips agents and engineers to:

- Rapidly tidy Markdown documents according to team rules using the "tidy first,
  fix the rest" approach.
- Run report-only checks in CI or pre-commit hooks to detect formatting defects.
- Configure rule policies (`off`, `warn`, `error`, `fix`), parameters, and
  profiles (`.mdtidyrc`).
- Investigate and resolve rule violations by querying authoritative `perldoc`
  documentation for individual rules.
- Inspect retained code/link lines and correction iterations with verbose
  output, while distinguishing informational findings from violations.
- Preserve imported or generated Markdown using configurable region markers
  while checking and tidying the surrounding document.

## Navigation

- [SKILL.md](SKILL.md): Complete operational procedure, command syntax, rule
  configuration options, extended rules (`MD301`–`MD308`), and `perldoc` lookup
  routes.
- [Changelog](CHANGELOG.md): Changes to the operational guidance.

## Research and Sources

- `mdtidy` CLI manual: Command-line options, exit statuses, and diagnostics
  documented in `perldoc mdtidy`.
- `Markdown::Tidy::Config`: Configuration file discovery, profile grammar, and
  rule parameter schemas documented in `perldoc Markdown::Tidy::Config`.
- `Markdown::Tidy::Rule::*`: Individual rule behavior, exceptions, and repair
  constraints documented in `perldoc Markdown::Tidy::Rule::MDXXX`.
- [Agent Skills Specification](https://agentskills.io/specification): Standards
  and structure for AI agent skill directories.
- [Prettier ignore documentation](https://prettier.io/docs/ignore): Source of
  the default range-marker spellings. Prettier additionally requires blank
  lines before the markers; mdtidy's full contract is in `Markdown::Tidy` POD.
