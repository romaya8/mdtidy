use strict;
use warnings;
use Test::More;
use Markdown::Tidy::Document;
use Markdown::Tidy::Edit;

my $start = '<!-- prettier-ignore-start -->';
my $end = '<!-- prettier-ignore-end -->';
sub doc {Markdown::Tidy::Document->new(bytes => $_[0], @_[1 .. $#_])}

subtest 'opaque regions retain source positions and fence boundaries' => sub {
    my $bytes = "before\r\n$start\r\n```\r\n# hidden\r\n$end\r\nafter\n";
    my $d = doc($bytes);
    my $r = $d->protected_ranges;
    is_deeply($r, [{start_byte => 8, end_byte => length($bytes) - 6,
        first_line => 2, last_line => 5, unterminated => 0}], 'exact inclusive marker range');
    is($d->bytes, $bytes, 'source untouched');
    is_deeply($d->fences, [], 'payload fence cannot escape region');
    is(join('', map {$_->bytes} @{$d->blocks}), $bytes, 'blocks roundtrip');
    ok($d->is_protected_line(4), 'payload line protected');
    ok(!$d->is_protected_line(6), 'outside line available');
    ok(!$d->is_protected_span(9, 9), 'empty span has no byte overlap');
};
subtest 'nesting, stray ends and EOF are conservative' => sub {
    my $d = doc("$end\n$start\n$start\nx\n$end\ny");
    my $r = $d->protected_ranges;
    is(scalar(@$r), 2, 'stray line and unterminated outer range');
    is($r->[1]{last_line}, 6, 'protect to EOF');
    ok($r->[1]{unterminated}, 'missing outer end');
    is_deeply([map {$_->{kind}} @{$d->protection_errors}],
        [qw(stray-end nested-start unterminated)], 'structural errors in scan order');
};
subtest 'existing code, containers and initial YAML win over markers' => sub {
    for my $bytes ("```md\n$start\n$end\n```\n", "    $start\n    $end\n",
        "> $start\n> $end\n", "- item\n  $start\n  $end\n",
        "---\ntext: |\n  $start\n  $end\n---\n") {
        is_deeply(doc($bytes)->protected_ranges, [], 'marker in literal/container context ignored');
    }
    my $d = doc("```\nx\nEND\n", protect_start => '```', protect_end => 'END');
    is(scalar(@{$d->protected_ranges}), 1, 'custom marker precedes new fence');
    is_deeply(doc("---\nx\n---\n", protect_start => '---', protect_end => 'END')->protected_ranges,
        [], 'terminated initial YAML precedes custom delimiter marker');
};
subtest 'central edit guard rolls back forbidden changes' => sub {
    my $bytes = "before\n$start\nsecret\n$end\nafter\n";
    for my $change (
        [index($bytes, 'secret'), index($bytes, 'secret') + 6, 'public'],
        [index($bytes, 'secret'), index($bytes, 'secret'), 'new'],
        [index($bytes, $start), index($bytes, $start), 'prefix'],
        [0, length($bytes), 'replacement'],
    ) {
        my $d = doc($bytes);
        eval {$d->_with_rule_context(operation => 'tidy', policy => 'fix', rule_id => 'MD009',
            code => sub {$d->apply_edit(Markdown::Tidy::Edit->new(rule_id => 'MD009',
                revision => $d->revision, start_byte => $change->[0], end_byte => $change->[1],
                replacement => $change->[2], reason => 'guard test'))})};
        like($@, qr/protect/i, 'forbidden edit rejected');
        is($d->bytes, $bytes, 'rollback preserves original');
        is($d->revision, 0, 'rollback revision');
    }
};

subtest 'byte, line and span queries follow the range metadata' => sub {
    my $d = doc("a\r\n$start\r\nx\r\n$end\r\nb\n$end\nc\r$start\ny\n$end\nd\n$start\nz");
    my $r = $d->protected_ranges;
    is(scalar(@$r), 4, 'regions, stray end and unterminated region');
    my $len = length($d->bytes);
    my $in_byte = sub {my $o = shift; grep {$o >= $_->{start_byte} && $o < $_->{end_byte}} @$r};
    is(join('', map {$d->is_protected_byte($_) ? 1 : 0} -1 .. $len + 1),
        join('', map {$in_byte->($_) ? 1 : 0} -1 .. $len + 1), 'byte offsets');
    is(join(',', map {$d->is_protected_line($_) ? 1 : 0} 0 .. 14),
        '0,0,1,1,1,0,1,0,1,1,1,0,1,1,0', 'lines, including CR line ending');
    ok(!$d->is_protected_line(undef), 'undefined line');
    my @wrong;
    for my $s (0 .. $len) {
        for my $e ($s .. $len) {
            my $want = $s < $e && grep {$s < $_->{end_byte} && $e > $_->{start_byte}} @$r;
            push @wrong, "$s-$e" if !$d->is_protected_span($s, $e) != !$want;
        }
    }
    is("@wrong", '', 'every span');
    ok(!doc('plain')->is_protected_line(1), 'no regions');
};

done_testing;
