use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Path::Tiny qw(path);
use IO::Any;
use Capture::Tiny qw(capture);
use Cwd           qw(abs_path getcwd);
use Markdown::Tidy;
my $script  = abs_path('script/mdtidy');
my $library = abs_path('lib');

sub cli {
    my ($input, @args) = @_;
    my ($stdout, $stderr, $exit) = capture {
        open my $in, '|-', $^X, "-I$library", $script, @args or die "Cannot pipe to script: $!";
        binmode $in, ':raw';
        print {$in} $input;
        close $in;
        return $?;
    };
    return ($exit >> 8, $stdout, $stderr);
}
subtest 'help, inspection and check-only behavior' => sub {
    my ($status, $out, $err) = cli('', '--help');
    is($status, 0, 'help success');
    like($out, qr/mdtidy.*Markdown/s, 'help displays POD');
    is($err, '', 'help has no error');
    ($status, $out, $err) = cli('', '--version');
    is($status, 0, 'version success');
    is($out, Markdown::Tidy->version . "\n", 'version matches Markdown::Tidy->version');
    is($err, '', 'version has no error');
    ($status, $out, $err) = cli('', '--version', 'ignored.md');
    is($status, 0, 'version with arguments success');
    is($out, Markdown::Tidy->version . "\n", 'version matches Markdown::Tidy->version');
    is($err, '', 'version has no error');
    ($status, $out, $err) = cli("valid\r\n", '--noprofile', '--all=off');
    is($status, 0,  'stdin check success');
    is($out,    '', 'plain stdin check emits no formatted output');
    is($err,    '', 'clean input silent');
    ($status, $out, $err) = cli('', '--noprofile', '--dump-config');
    is($status, 0, 'configuration inspection works while rules pending');
    like($out, qr/MD302/, 'effective configuration printed');
    ($status, $out, $err) = cli('', '--noprofile', '--list-rules');
    like($out, qr/MD001.*error/, 'catalog listing');
};
subtest 'marker options are shared by CLI and profiles' => sub {
    my ($status, $out, $err) = cli('', '--noprofile', '--protect-start=[.*]',
        '--protect-end=END', '--dump-config');
    is($status, 0, 'marker options accepted');
    like($out, qr/"protect-start"\s*:\s*"\[\.\*\]"/, 'literal marker in dump');
    for my $arg ('--protect-start=', '--protect-end', '--no-protect-start') {
        ($status, $out, $err) = cli('', '--noprofile', $arg);
        is($status, 2, 'invalid marker rejected before input');
    }
};
subtest 'protected bytes survive CLI modes and repeated tidying' => sub {
    my $dir = path(tempdir(CLEANUP => 1));
    my $protected = "<!-- prettier-ignore-start -->\r\n# Pasted Ticket\r\n"
        . "\tExported ticket text with trailing spaces  \r\n\r\n\r\n"
        . "<!-- prettier-ignore-end -->\r\n";
    my $input = "before  \n$protected" . "after  \n";
    my $expected = "before\n$protected" . "after\n";
    my @options = ('--noprofile', '--all=off', '--MD009=fix', '--MD047=fix');
    my ($status, $out, $err) = cli($input, @options);
    is($status, 1, 'report-only outside findings');
    like($err, qr/:1:.*MD009/, 'original first outside line');
    like($err, qr/:8:.*MD009/, 'original last outside line');
    unlike($err, qr/(?:\A|\n)-:[2-7]:/, 'no protected findings');
    ($status, $out, $err) = cli($input, @options, '--output=-');
    is($status, 0, 'stdout tidy succeeds');
    is($out, $expected, 'stdin/stdout preserve protected CRLF and whitespace');
    my $file = $dir->child('ticket.md');
    $file->spew_raw($input);
    ($status, $out, $err) = cli('', @options, '--verbose', '--inplace', "$file");
    is($status, 0, 'inplace succeeds');
    is($file->slurp_raw, $expected, 'inplace preserves protected bytes');
    ($status, $out, $err) = cli('', @options, '--inplace', "$file");
    is($status, 0, 'repeat succeeds');
    is($file->slurp_raw, $expected, 'second inplace is byte-identical');
    my $destination = $dir->child('output.md');
    ($status, $out, $err) = cli($input, @options, '--output', "$destination");
    is($status, 0, 'named output succeeds');
    is($destination->slurp_raw, $expected, 'named output preserves protected bytes');
    my $custom = "BEGIN\n# Hidden  \nEND\n";
    ($status, $out, $err) = cli($custom, @options, '--protect-start=BEGIN',
        '--protect-end=END', '--output=-');
    is($status, 0, 'custom marker runtime wiring');
    is($out, $custom, 'custom region unchanged');
};
subtest 'MD302 statuses, policy reporting and zero output' => sub {
    my $dir = tempdir(CLEANUP => 1);
    for my $policy (qw(off warn error fix)) {
        IO::Any->spew(["$dir/out"], 'sentinel');
        my ($status, $out, $err) =
            cli("a\xff", '--noprofile', '--all=off', "--MD302=$policy", '--output', "$dir/out");
        is($status,                      3,          "incomplete status under $policy");
        is($out,                         '',         'no stdout for incomplete input');
        is(IO::Any->slurp(["$dir/out"]), 'sentinel', 'no incomplete file write');
        if ($policy eq 'off') {unlike($err, qr/MD302/, 'off suppresses rule finding')}
        else {
            like($err, qr/MD302.*$policy.*Invalid UTF-8/, 'policy finding');
            like($err, qr/byte 1/,                        'byte location');
        }
        like($err, qr/incomplete/i, 'incomplete analysis explained');
        ($status, $out, $err) =
            cli("\xff", '--noprofile', '--all=off', "--MD302=$policy", '--output=-');
        is($status, 3,  'incomplete stdout request status');
        is($out,    '', 'no incomplete stdout bytes');
    }
};
subtest 'usage errors precede reads or writes; operational status' => sub {
    for my $args (
        ['--inplace',    '--output=out', 'missing'],
        ['--inplace',    '-'],
        ['--output=out', 'a', 'b'],
        ['-',            'missing'],
        ['--unknown'],
        ['--ignore-front-matter'],
        ['--MD999=error',            'missing'],
        ['--MD013-line-length=oops', 'missing']
    ) {
        my ($status, $out, $err) = cli('', '--noprofile', @$args);
        is($status, 2,  'invalid usage/configuration');
        is($out,    '', 'no formatted output');
        unlike($err, qr/Cannot read|opening file/, 'usage validated before source access');
    }
    my $pending_dir = tempdir(CLEANUP => 1);
    path($pending_dir, 'Markdown/Tidy/Rule')->mkpath;
    path($pending_dir, 'Markdown/Tidy/Rule/MD999.pm')->spew(
        q{
package Markdown::Tidy::Rule::MD999;
use Moose;
extends 'Markdown::Tidy::Rule';
sub metadata {
    return {
        id                    => 'MD999',
        description           => 'Pending test rule',
        implementation_status => 'pending',
        default_policy        => 'off',
        aliases               => [],
        tags                  => [],
        parameters            => {},
    };
}
1;
}
    );
    my ($status, $out, $err);
    {
        local $ENV{PERL5LIB} = join(':', $pending_dir, $ENV{PERL5LIB} // ());
        ($status, $out, $err) = cli('', '--noprofile', '--MD999=error', 'missing');
    }
    is($status, 2, 'enabled pending rules are configuration errors');
    like($err, qr/pending.*MD999/s, 'required pending IDs reported');
};
subtest 'missing named inputs report one operational error per operand' => sub {
    local $ENV{LC_ALL} = 'C';
    my $dir = tempdir(CLEANUP => 1);
    my ($missing, $dangling, $valid, $destination) =
        map {"$dir/$_"} ("missing-\xc3\xa4.md", 'dangling.md', 'valid.md', 'output.md');
    my $multiline = "$dir/missing\r\n.md";
    symlink 'absent.md', $dangling or die $!;
    my @options = ('--noprofile', '--all=off');
    for my $mode ([], ['--inplace']) {
        for my $case (
            [$missing, $missing],
            [$dangling, $dangling],
            [$multiline, "$dir/missing\\r\\n.md"],
        ) {
            my ($operand, $display) = @$case;
            my ($status, $out, $err) = cli('', @options, @$mode, $operand);
            is($status, 3, 'missing source is an operational error');
            is($out, '', 'missing source emits no stdout');
            is($err, "$display: No such file or directory\n", 'one diagnostic names the operand');
        }
    }
    ok(!-e $missing && !-e "$dir/absent.md" && !-e $multiline, 'inplace creates no input');

    my $before = "trailing   \n";
    path($valid)->spew_raw($before);
    my ($status, $out, $err) = cli('', @options, '--MD009=error', $missing, $valid, '');
    is($status, 3, 'missing input status takes precedence over rule and usage errors');
    like($err, qr/^\Q$valid\E:1:.*MD009/m, 'check processes the next valid input');
    like($err, qr/Usage: invalid source path/, 'later invalid operand still reports usage');
    ($status, $out, $err) = cli('', @options, '--MD009=fix', '--inplace', $missing, $valid);
    is($status, 3, 'mixed inplace run reports the missing input');
    like($err, qr/\A\Q$missing\E: No such file or directory\n/,
        'mixed run reports the missing input before the next file diff');
    is(path($valid)->slurp_raw, "trailing\n", 'inplace updates the next valid input');

    symlink 'loop.md', "$dir/loop.md" or die $!;
    path($valid)->spew_raw($before);
    for my $invalid ($dir, "$dir/loop.md", '') {
        ($status, $out, $err) =
            cli('', @options, '--MD009=fix', '--inplace', $valid, $invalid);
        is($status, 2, 'non-missing invalid inplace operand remains a usage error');
        like($err, qr/^Usage: --inplace/, 'inplace preflight diagnostic retained');
        is(path($valid)->slurp_raw, $before, 'inplace preflight prevents sibling writes');
    }

    path($destination)->spew_raw('sentinel');
    ($status, $out, $err) = cli('', @options, "--output=$destination", $missing);
    is($status, 3, 'missing input with a named output returns status 3');
    is($err, "$missing: No such file or directory\n", 'named output uses the same diagnostic');
    is(path($destination)->slurp_raw, 'sentinel', 'missing input leaves destination intact');
    ($status, $out, $err) = cli('', @options, "--output=$dir", $missing);
    is($status, 2, 'invalid destination takes precedence over missing source');
    like($err, qr/^Usage: destination/, 'invalid destination reports usage');
};
subtest 'missing input uses the path appropriate to the CLI mode' => sub {
    local $ENV{LC_ALL} = 'C';
    my $dir = tempdir(CLEANUP => 1);
    my @options = ('--noprofile', '--all=off', '--MD009=fix');
    my $before = "trailing   \n";
    my $valid = path($dir, 'valid.md');
    $valid->spew_raw($before);
    my $operand = "$dir/absent/../valid.md";
    my ($status, $out, $err) = cli('', @options, $operand);
    is($status, 1, 'check processes the existing normalized source');
    like($err, qr/^\Q$operand\E:1:.*MD009/m, 'check reports under the original spelling');
    ($status, $out, $err) = cli('', @options, '--inplace', $operand);
    is($status, 3, 'inplace requires the original operand to resolve');
    is($err, "$operand: No such file or directory\n", 'inplace names the missing raw operand');
    is($valid->slurp_raw, $before, 'inplace leaves the normalized file intact');
    SKIP: {
        skip 'literal backslash filename test is Linux-specific', 3 unless $^O eq 'linux';
        my $raw = "$dir/raw\\name.md";
        path($raw)->spew_raw($before);
        ($status, $out, $err) = cli('', @options, '--inplace', $raw);
        is($status, 3, 'inplace requires the normalized source to resolve');
        is($err, "$raw: No such file or directory\n", 'inplace names the supplied operand');
        is(path($raw)->slurp_raw, $before, 'inplace leaves the raw file intact');
    }
};
subtest 'output modes and unchanged in-place files' => sub {
    my $dir = tempdir(CLEANUP => 1);
    IO::Any->spew(["$dir/in.md"], "same\r\n");
    chmod 0640, "$dir/in.md" or die $!;
    my $inode = (stat "$dir/in.md")[1];
    my ($status, $out, $err) = cli('', '--noprofile', '--all=off', '--inplace', "$dir/in.md");
    is($status,                        0,      'inplace success');
    is((stat "$dir/in.md")[1],         $inode, 'unchanged file not rewritten');
    is((stat "$dir/in.md")[2] & 07777, 0640,   'permissions intact');
    ($status, $out, $err) = cli('', '--noprofile', '--all=off', '--output=-', "$dir/in.md");
    is($status, 0,          'stdout output success');
    is($out,    "same\r\n", 'stdout carries exact bytes');
    ($status, $out, $err) = cli('stdin', '--noprofile', '--all=off', "--output=$dir/out.md");
    is($status, 0, 'named output success');
    ok(-f "$dir/out.md", 'destination created');
    is(-f "$dir/out.md" ? IO::Any->slurp(["$dir/out.md"]) : undef, 'stdin', 'named output bytes');
};
subtest 'inplace and output write through symlinks to the resolved file' => sub {
    my $dir  = tempdir(CLEANUP => 1);
    my @fix  = ('--noprofile', '--all=off', '--MD009=fix');
    my $file = path($dir, 'real.md');
    mkdir "$dir/sub" or die $!;
    symlink '../real.md', "$dir/sub/link" or die $!;
    symlink 'sub/link',   "$dir/chain"    or die $!;
    $file->spew("trailing   \n");
    my ($status, $out, $err) = cli('', @fix, '-v', '--inplace', "$dir/chain");
    is($status,      0,            'inplace through relative symlink chain succeeds') or diag $err;
    is($file->slurp, "trailing\n", 'resolved target tidied');
    like($err, qr/^\Q$dir\E\/chain: info:/m, 'report names the given path');

    symlink 'new.md', "$dir/dangling" or die $!;
    ($status, $out, $err) = cli("x   \n", @fix, "--output=$dir/dangling");
    is($status,                     0,     'output through dangling symlink succeeds') or diag $err;
    is(path($dir, 'new.md')->slurp, "x\n", 'dangling output symlink creates its target');

    symlink 'sub', "$dir/dir-link" or die $!;
    ($status, $out, $err) = cli('', @fix, '--inplace', "$dir/dir-link");
    is($status, 2, 'inplace rejects a symlink to a directory') or diag $err;
};
subtest 'shared Boolean grammar and exact option names' => sub {
    for my $args (
        ['--NOPROFILE'],
        ['--noprofile', '--MD013-IGNORE-CODE-BLOCKS'],
        ['--noprofile', '--NO-MD013-IGNORE-CODE-BLOCKS'],
        ['--noprofile', '--no-MD013-ignore-code-blocks'],
        ['--noprofile', '--MD013-ignore-code-blocks', 'false']
    ) {
        my ($status, $out, $err) = cli('valid', '--all=off', @$args);
        is($status, 0,  'valid Boolean spelling reaches shared Config') or diag $err;
        is($out,    '', 'plain check stays silent');
    }
    for my $option ('--out=-', '-inplace', '--nonoprofile', '--h', '--H') {
        my ($status, $out, $err) = cli('valid', '--noprofile', '--all=off', $option);
        is($status, 2, 'reject abbreviation or unintended alias');
    }
};
subtest 'help is an option, while option values and post-delimiter paths are literal' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $cwd = getcwd();
    chdir $dir or die $!;
    IO::Any->spew(['--help'], "--all=off\n");
    my ($status, $out, $err) = cli('', '--profile', '--help', '--dump-profile');
    is($status, 0, 'profile named --help is read');
    like($out, qr/\Q$dir\/--help\E\n--all=off/, 'profile value is not interpreted as help');
    ($status, $out, $err) = cli('literal output', '--noprofile', '--all=off', '--output', '--help');
    is($status,                    0,                'output named --help accepted');
    is($out,                       '',               'named output emits no help');
    is(IO::Any->slurp(['--help']), 'literal output', 'literal output filename written');
    ($status, $out, $err) = cli('', '--noprofile', '--all=off', '--', '--help');
    is($status, 0,  'post-delimiter file checked');
    is($out,    '', 'post-delimiter filename does not trigger help');
    chdir $cwd or die $!;
};
subtest 'inspection rejects document operands and output modes before I/O' => sub {
    for my $mode ('--dump-profile', '--dump-config', '--list-rules') {
        for my $args (['not-a-real-file.md'], ['--output=-'], ['--inplace', 'missing.md']) {
            my ($status, $out, $err) = cli('', '--noprofile', $mode, @$args);
            is($status, 2,  'inspection conflict is usage error');
            is($out,    '', 'no inspection or formatted output');
            like(
                $err,
                qr/inspection.*(?:input|output)/i,
                'inspection conflict explains rejected mode'
            );
            unlike($err, qr/Cannot read|opening file/, 'no document access before rejection');
        }
    }
};
subtest 'inplace CLI execution with multiple rules' => sub {
    my $dir  = tempdir(CLEANUP => 1);
    my $file = path($dir, 'test.md');
    $file->spew("Line with trailing spaces   \n");

    my ($status, $out, $err) =
        cli('', '--noprofile', '--all=off', '--MD009=fix', '--inplace', "$file");
    is($status,      0,                             'mdtidy --inplace exited successfully');
    is($file->slurp, "Line with trailing spaces\n", 'file updated in place');
    like($err, qr/MD009: trailing spaces/, 'reported edit reason captured on stderr');
    like($err, qr/--- original/s,          'unified diff captured on stderr');
    is($out, '', 'no stdout output for inplace write');
};
subtest 'report-only reasons retain original coordinates after potential line changes' => sub {
    my $dir  = tempdir(CLEANUP => 1);
    my $file = path($dir, 'input.md');
    my $source =
          "one\n\n\n\nordinary prose that can wrap into shorter lines\n\n"
        . "# repeated long text is unsafe to wrap\n\n"
        . "# repeated long text is unsafe to wrap\n";
    $file->spew_raw($source);
    my ($status, $out, $err) = cli(
        '',            '--noprofile',            '--all=off', '--MD012=fix',
        '--MD013=fix', '--MD013-line-length=20', "$file"
    );
    is($status,          1,       'original fixable findings still fail check');
    is($out,             '',      'no formatted output');
    is($file->slurp_raw, $source, 'report-only source is unchanged');
    like(
        $err,
        qr/:5:1: MD013 fix: Line length\n(?!  Automated)/,
        'fixable prose is not marked unavailable'
    );

    for my $line (7, 9) {
        like(
            $err,
            qr/:$line:1: MD013 fix: Line length\n  Automated fix is not possible:/,
            "unavailable finding keeps original line $line"
        );
    }
};
subtest 'report-only list reasons distinguish retained items from wrapped siblings' => sub {
    my $file = 't/fixtures/rules/05_code/MD013_multiline_code_guards.md';
    my $unavailable =
        "  Automated fix is not possible: Safe paragraph wrapping is unavailable for this line\n";
    my ($status, undef, $err) = cli('', '--profile', "$file.options", $file);
    is($status, 1, 'overlong input fails report-only check');
    is(
        $err,
        "$file:1:1: MD013 fix: Line length\n$unavailable"
            . "$file:3:1: MD013 fix: Line length\n"
            . join('', map {"$file:$_:1: MD013 fix: Line length\n$unavailable"} 5, 11, 16, 19, 20, 22, 23),
        'retained or unclaimed rows are unavailable at their original lines'
    );
};
subtest 'list wrapping repairs lazy indentation and can preserve soft breaks' => sub {
    my $dir  = tempdir(CLEANUP => 1);
    my $file = path($dir, 'list.md');
    my $input = join "\r\n",
        '1. First item with several words', '  lazy continuation', '1. Short item', '    donor width';
    $file->spew_raw($input);
    my @options = (
        '--noprofile', '--all=off', '--MD013=fix', '--MD013-line-length=24',
        '--MD013-reflow-list-items=false',
    );
    my ($status, undef, $err) = cli('', @options, "$file");
    is($status, 1, 'report-only finds the original long line');
    is($err, "$file:1:1: MD013 fix: Line length\n", 'the original finding is fixable');
    is($file->slurp_raw, $input, 'report-only preserves the input');

    ($status) = cli('', @options, '--inplace', "$file");
    is($status, 0, 'in-place tidy resolves the finding');
    my $expected = join "\r\n", '1. First item with', '    several words', '    lazy continuation',
        '1. Short item', '    donor width';
    is(
        $file->slurp_raw,
        $expected,
        'wrapping and repair use the borrowed width and preserve the original line ending style'
    );
};
subtest 'list wrapping respects physical boundaries when repairing indentation' => sub {
    my @cases = (
        ['mixed terminators', "1. First item with several words\r\n  lazy continuation\n"],
        ['empty item', "- First item with several words\n- \nlazy continuation\n"],
        ['empty task item', "- First item with several words\n- [ ]\nlazy continuation\n"],
        ['potential Setext underline', "- First item with several words\nlazy continuation =\n"],
        [
            'potential Setext underline in a sibling',
            "- First item with several words lazy continuation =\n- Short item\nlazy text\n",
        ],
        [
            'existing Setext heading in a sibling',
            "- First item with several words\n  =\n- Short item\nlazy text\n",
        ],
        [
            'potential Setext underline beside a multiline span',
            "- A first item with many ordinary words `code\n  valid` words words =\n- Short\nlazy text\n",
            20,
        ],
    );
    for my $case (@cases) {
        my ($label, $input, $limit) = @$case;
        $limit //= 16;
        my ($status, $out) = cli(
            $input, '--noprofile', '--all=off', '--MD013=fix', "--MD013-line-length=$limit", '--output', '-',
        );
        is($status, 1, "$label leaves the long line unavailable");
        is($out, $input, "$label retains the input bytes");
    }
};
subtest 'list indentation repair preserves explicit hard breaks' => sub {
    my $input = "- A first item with many ordinary words that need reflow  \n lazy text\n";
    my ($status, $out) = cli(
        $input, '--noprofile', '--all=off', '--MD013=fix', '--MD013-line-length=24',
        '--MD013-reflow-list-items=false', '--output', '-',
    );
    is($status, 1, 'a hard break prevents the otherwise possible repair');
    is($out, $input, 'the paragraph retains its hard break');
};
subtest 'report-only claims only the fixable items after a continuation paragraph' => sub {
    my $input = <<'MARKDOWN';
- Parent item.

  Later paragraph.
- A sibling with several words including supercalifragilisticexpialidocious
 lazy continuation
- [bracket label that cannot fit]
MARKDOWN
    my ($status, undef, $err) =
        cli($input, '--noprofile', '--all=off', '--MD013=fix', '--MD013-line-length=24');
    is($status, 1, 'report-only finds both long lines');
    is(
        $err,
        "-:4:1: MD013 fix: Line length\n"
            . "-:6:1: MD013 fix: Line length\n"
            . "  Automated fix is not possible: Safe paragraph wrapping is unavailable for this line\n",
        'the unbreakable item remains unavailable'
    );
};
subtest 'MD029 defaults to fix with explicit report-only overrides' => sub {
    my $source = "# List\n\n1. first\n2. second\n";
    my $dir = tempdir(CLEANUP => 1);
    my $file = path($dir, 'list.md');
    $file->spew_raw($source);
    my ($status, $out, $err) = cli('', '--noprofile', "$file");
    is($status, 1, 'default check finds prefix mismatch');
    like($err, qr/MD029 fix:/, 'default check labels fix policy');
    is($file->slurp_raw, $source, 'default check leaves bytes unchanged');
    for my $policy (qw(error warn)) {
        ($status, $out, $err) = cli('', '--noprofile', "--MD029=$policy", '--inplace', "$file");
        is($status, $policy eq 'error' ? 1 : 0, "$policy status follows override");
        is($file->slurp_raw, $source, "$policy override prevents correction");
    }
    ($status, $out, $err) = cli('', '--noprofile', '--inplace', "$file");
    is($status, 0, 'default inplace corrects eligible list');
    is($file->slurp_raw, "# List\n\n1. first\n1. second\n", 'only marker digits changed');

    ($status, $out, $err) = cli($source . "10. wide\n", '--noprofile');
    like($err, qr/:4:1: MD029 fix: .*\n(?!  Automated)/, 'safe marker has no unavailable reason');
    like($err, qr/:5:1: MD029 fix: .*\n  Automated fix is not possible:/,
        'report-only explains width refusal beside a safe correction');
};
subtest 'report-only explains fenced whitespace alongside safe trims' => sub {
    my $source = "prose   \n\n```diff\n \n```\n";
    my ($status, $out, $err) = cli($source, '--noprofile', '--all=off', '--MD009=fix');
    is_deeply([$status, $out], [1, ''], 'report-only fails without formatted output');
    like($err, qr/:1:6: MD009 fix: Trailing spaces\.\n(?!  Automated)/,
        'prose trim remains available');
    like($err, qr/:4:1: MD009 fix: Trailing spaces\.\n  Automated fix is not possible: Trailing whitespace in fenced code/,
        'fenced payload has an original-snapshot unavailable reason');
};
subtest 'verbose aliases, info findings and correction iterations use stderr' => sub {
    my $source = "```text\nlong code cannot be wrapped safely\n```\n\n"
        . "[long link](https://example.com/a-very-long-path)\n";
    my @options = ('--noprofile', '--all=off', '--MD013=fix', '--MD013-line-length=20');
    my ($status, $out, $err) = cli($source, @options);
    is_deeply([$status, $out, $err], [0, '', ''], 'info-only check is silent and succeeds');
    for my $verbose ('-v', '--verbose') {
        ($status, $out, $err) = cli($source, @options, $verbose, '--output=-');
        is($status, 0,       "$verbose info-only tidy succeeds");
        is($out,    $source, 'stdout contains Markdown only');
        like($err, qr/:2:1: MD013 info: .*Code block/, 'verbose explains unbreakable code');
        like($err, qr/:5:1: MD013 info: .*Link/,       'verbose explains indivisible link');
        like(
            $err,
            qr/info: correction iteration 1: unchanged/,
            'verbose reports final no-change iteration'
        );
        like($err, qr/info: 1 correction iteration tried/, 'verbose reports iteration total');
    }
    ($status, $out, $err) = cli($source, @options, '-v');
    like(
        $err,
        qr/info: 0 correction iterations tried.*report-only/,
        'report-only assessments are not correction iterations'
    );
    ($status, $out, $err) =
        cli("long prose must wrap and no longer exceed the limit\n", @options, '-v', '--output=-');
    is($status, 0, 'verbose retains normal corrections');
    like($err, qr/info: correction iteration 1: changed/, 'productive iteration shown');
    unlike($out, qr/info:/, 'progress does not contaminate stdout');
    my $dir   = tempdir(CLEANUP => 1);
    my @files = map {path($dir, "$_.md")} qw(first second);
    $_->spew_raw($source) for @files;
    ($status, $out, $err) = cli('', @options, '-v', '--inplace', map {"$_"} @files);
    is($status, 0, 'multiple info-only files succeed');

    for my $file (@files) {
        like(
            $err,
            qr/\Q$file\E: info: correction iteration 1: unchanged/,
            'iteration numbering starts at one for each input'
        );
    }
};
subtest 'report-only explains later unavailable JSON without shifting its location' => sub {
    my $source = "```json\n{\"a\":1}\n```\n\n```json\n{bad}\n```\n";
    my ($status, $out, $err) = cli($source, '--noprofile', '--all=off', '--MD307=fix');
    is($status, 1, 'JSON findings remain actionable');
    like(
        $err,
        qr/:2:1: MD307 fix: JSON fenced code is not formatted\.\n(?!  Automated)/,
        'first JSON fix remains available'
    );
    like(
        $err,
        qr/:6:.*MD307 fix: Invalid JSON.*\n  Automated fix is not possible: Invalid JSON/,
        'later invalid JSON explained on original line'
    );
};
done_testing;
