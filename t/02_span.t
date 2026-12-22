use strict;
use warnings;
use Test::More;
use Markdown::Tidy;
use Markdown::Tidy::Document;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Rule::MD034;
use Markdown::Tidy::Util::Span;
use Markdown::Tidy::Util::Bytes;

sub doc {Markdown::Tidy::Document->new(bytes => $_[0])}
sub fenced_lines {my $d = shift; join ',', map {Markdown::Tidy::Util::Span::is_fenced_line($d, $_)} @_}
sub span_mask {
    my $d = shift;
    join '', map {Markdown::Tidy::Util::Span::is_in_code_span($d, $_)} 0 .. length($d->bytes);
}

subtest 'fenced lines and bytes' => sub {
    my $d = doc("a\r\n```\r\nin\r\n```\rb\n~~~\nopen\n");
    is(fenced_lines($d, 0 .. 8), '0,0,1,1,1,0,1,1,0', 'CRLF, CR and unterminated fences');
    is(join('', map {Markdown::Tidy::Util::Span::is_fenced_byte($d, $_)} 0 .. length($d->bytes)),
        '000' . ('1' x 13) . '00' . ('1' x 9) . '0', 'fenced byte offsets');
    ok(Markdown::Tidy::Util::Span::is_fenced_span($d, 0, 4),  'span overlapping fence opener');
    ok(!Markdown::Tidy::Util::Span::is_fenced_span($d, 0, 3), 'span before fence');
    is(fenced_lines(doc(''), 0, 1), '0,0', 'empty document has no lines');
};

subtest 'inline code spans' => sub {
    my $d = doc("Intro `code` and ``a ` b`` x\n```\nin `fence`\n```\nlone ` tick\n"
            . "<!-- prettier-ignore-start -->\n`prot`\n<!-- prettier-ignore-end -->\n"
            . "end `y` z\n");
    my $spans = Markdown::Tidy::Util::Span::find_code_spans($d);
    is_deeply(
        [map {[@$_{qw(start_byte end_byte opener_len line column text raw)}]} @$spans],
        [
            [6,   12,  1, 1, 7,  'code',  '`code`'],
            [17,  26,  2, 1, 18, 'a ` b', '``a ` b``'],
            [131, 134, 1, 9, 5,  'y',     '`y`'],
        ],
        'spans skip fences and protected regions; single and double backticks'
    );
    is(span_mask($d), ('0' x 6) . ('1' x 6) . ('0' x 5) . ('1' x 9) . ('0' x 105) . '111' . ('0' x 4), 'offsets inside spans');
    $spans->[0]{raw} = 'changed';
    is(Markdown::Tidy::Util::Span::find_code_spans($d)->[0]{raw}, '`code`', 'defensive copies');
    is_deeply(
        [   map {[@$_{qw(line column text)}]}
                @{Markdown::Tidy::Util::Span::find_code_spans(doc("a\rb\r\nc ` y ` `  `\n"))}
        ],
        [[3, 3, 'y'], [3, 9, '  ']],
        'CR/CRLF line positions; one space stripped from each side unless all spaces'
    );
};

subtest 'inline code stays in its block' => sub {
    for my $case (
        ['paragraph break', "unmatched ` opener\n\nuse `real`\n", '`real`'],
        ['whitespace-only line', "unmatched ` opener\n \t\nuse `real`\n", '`real`'],
        ['ATX heading', "unmatched ` opener\n# Use `real`\n", '`real`'],
        ['sibling list items', "- unmatched ` opener\n- use `real`\n", '`real`'],
        ['initial YAML', "---\nkey: '`'\n---\nuse `real`\n", '`real`'],
        ['lazy quote continuation', "> use ``a\nb ` c``\n", "``a\nb ` c``"],
        ['indented code', "    echo `example\nuse `real`\n", '`real`'],
        ['indented paragraph continuation', "Use `a\n    b`\n", "`a\n    b`"],
    ) {
        my ($name, $input, $expected) = @$case;
        my $spans = Markdown::Tidy::Util::Span::find_code_spans(doc($input));
        is_deeply([map {$_->{raw}} @$spans], [$expected], $name);
    }
};

subtest 'escaped backticks in prose and literal backslashes in code' => sub {
    my $slash = chr(92);
    for my $case (
        ['escaped opener', "text ${slash}` here\nuse `real`\n", '`real`'],
        ['even backslashes', "text ${slash}${slash}`code`\n", '`code`'],
        ['unescaped remainder', "text ${slash}``code`\n", '`code`'],
        ['literal backslash before closer', "text `code${slash}`\n", "`code${slash}`"],
    ) {
        my ($name, $input, $expected) = @$case;
        my $spans = Markdown::Tidy::Util::Span::find_code_spans(doc($input));
        is_deeply([map {$_->{raw}} @$spans], [$expected], $name);
    }
};

subtest 'inline syntax and code span precedence' => sub {
    for my $case (
        ['code before tag', 'Use `left <a title="`tag">', '`left <a title="`'],
        ['code before autolink', 'Use `left <https://example.org/`tag>', '`left <https://example.org/`'],
        ['code inside link label', 'Use [`label`](https://example.org/`tag) then ` literal', '`label`'],
        ['escaped tag opener', 'Use \<a title="`code`">', '`code`'],
        ['invalid tag', 'Use <a title=`code`>', '`code`'],
        ['unfinished link', 'Use [guide](https://example.org/`code` here', '`code`'],
        ['ref-like prose', "Intro\n[guide]: https://example.org/`code`\n", '`code`'],
        ['link with title', "See [guide](https://example.org/`tag \"a title\").\nURL ` literal", undef],
        ['definition with title', "[guide]: https://example.org/`tag 'a title'\nURL ` literal", undef],
    ) {
        my ($name, $input, $expected) = @$case;
        my $spans = Markdown::Tidy::Util::Span::find_code_spans(doc($input));
        is_deeply([map {$_->{raw}} @$spans], [grep {defined} $expected], $name);
    }
};

subtest 'derived data follows document revisions' => sub {
    my $d = doc("`a`\n```\nx\n");
    is(fenced_lines($d, 1 .. 3), '0,1,1', 'initial fences');
    is(scalar @{Markdown::Tidy::Util::Span::find_code_spans($d)}, 1, 'initial spans');
    $d->_with_rule_context(
        rule_id   => 'MD009',
        operation => 'tidy',
        policy    => 'fix',
        code      => sub {
            $d->apply_edit(
                Markdown::Tidy::Edit->new(
                    rule_id     => 'MD009',
                    revision    => $d->revision,
                    start_byte  => 4,
                    end_byte    => 7,
                    replacement => '`b`',
                    reason      => 'test'
                )
            );
        }
    );
    is(fenced_lines($d, 1 .. 3), '0,0,0', 'fence removed after edit');
    is(scalar @{Markdown::Tidy::Util::Span::find_code_spans($d)}, 2, 'span added after edit');
    $d->_rollback;
    is(fenced_lines($d, 1 .. 3), '0,1,1', 'fences restored after rollback');
    is(scalar @{Markdown::Tidy::Util::Span::find_code_spans($d)}, 1, 'spans restored after rollback');
};

subtest 'MD034 masks through CRLF and CR' => sub {
    my $rule = Markdown::Tidy::Rule::MD034->new;
    for my $eol ("\r\n", "\r") {
        my $input = "Run `code${eol}http://example.org/in` http://example.org/out";
        my $diagnostics = $rule->check(document => doc($input));
        is_deeply(
            [map {[@$_{qw(line column)}]} @$diagnostics],
            [[2, 24]],
            $eol eq "\r" ? 'bare CR and closing line at EOF' : 'CRLF and closing line at EOF'
        );
    }
};

# Guards against quadratic rescans: per-line queries must not re-split the
# document, and code spans must be located once per document revision.
subtest 'check work does not grow with per-line queries' => sub {
    my %calls;
    my $lines = \&Markdown::Tidy::Util::Bytes::lines;
    my $scan  = \&Markdown::Tidy::Util::Span::_scan_inline_ranges;
    no warnings 'redefine';
    local *Markdown::Tidy::Util::Bytes::lines = sub {++$calls{lines}; goto &$lines};
    local *Markdown::Tidy::Util::Span::_scan_inline_ranges = sub {++$calls{scan}; goto &$scan};
    my $count = sub {
        my ($n) = @_;
        %calls = ();
        my $md = "# Title\n\n" . join('', map {"Text `c$_` <b>x</b> [l](#title)\n\n"} 1 .. $n)
            . "```\ncode\n```\n";
        Markdown::Tidy->new->check(source => \$md);
        return {%calls};
    };
    my ($small, $large) = map {$count->($_)} 5, 40;
    is($large->{lines}, $small->{lines}, 'line splits independent of document length');
    is($large->{scan},  1,               'code spans located once per revision');
};

done_testing;
