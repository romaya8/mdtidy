use strict;
use warnings;
use Test::More;
use Monkey::Patch::Action qw(patch_package);
use Encode                qw(encode);
use Markdown::Tidy::Document;
ok(eval {require Markdown::Tidy::Edit; require Markdown::Tidy::Edits; 1}, 'edit components load')
    or BAIL_OUT('edits missing');
sub doc {Markdown::Tidy::Document->new(bytes => $_[0])}

sub edit {
    my ($d, $start, $end, $replacement, %extra) = @_;
    Markdown::Tidy::Edit->new(
        rule_id     => 'MD009',
        revision    => $d->revision,
        start_byte  => $start,
        end_byte    => $end,
        replacement => $replacement,
        reason      => 'Changed current line.',
        %extra
    );
}

sub fix {
    my ($d, $code, %extra) = @_;
    $d->_with_rule_context(
        rule_id   => 'MD009',
        operation => 'tidy',
        policy    => 'fix',
        code      => $code,
        %extra
    );
}
subtest 'sequential application, refreshed snapshots and replay' => sub {
    my $d   = doc("A\n\nB\n");
    my $old = $d->blocks->[2];
    fix($d,
        sub {
            ok($d->apply_edit(edit($d, 0, 0, "prefix\n")), 'insert immediately');
            is($d->bytes,                   "prefix\nA\n\nB\n", 'new bytes visible immediately');
            is($d->blocks->[2]->start_byte, 10,                 'shifted block refreshed');
            ok($d->apply_edit(edit($d,  10, 11, 'C')), 'current shifted replacement');
            ok(!$d->apply_edit(edit($d, 10, 11, 'C')), 'no-op false');
            ok($d->apply_edit(edit($d,  10, 11, 'B')), 'undo retained');
        }
    );
    is($d->revision,           3,     'one revision per byte-changing edit');
    is(scalar @{$d->edit_log}, 3,     'flat log excludes no-ops');
    is($old->bytes,            "B\n", 'old block still readable');
    is($old->revision,         0,     'old snapshot revision');
    my $replayed = $d->original_bytes;
    my $rev      = 0;
    for my $e (@{$d->edit_log}) {
        is($e->revision, $rev++, 'sequential before revision');
        substr($replayed, $e->start_byte, $e->end_byte - $e->start_byte, $e->replacement);
    }
    is($replayed, $d->bytes, 'flat replay matches bytes');
    my $log = $d->edit_log;
    pop @$log;
    is(scalar @{$d->edit_log}, 3, 'defensive log');
};
subtest 'Unicode edit projection and immutability' => sub {
    my $u = doc(encode('UTF-8', "a\x{e4}\x{1f600}\n"));
    fix($u, sub {$u->apply_edit(edit($u, 1, 3, encode('UTF-8', "\x{f6}")))});
    my $hash = $u->edit_log->[0]->as_hash;
    is_deeply(
        [sort keys %$hash],
        [sort qw(rule_id revision start_byte end_byte replacement reason)],
        'six-field projection'
    );
    is($hash->{replacement}, "\x{f6}", 'replacement decoded for JSON');
    eval {$u->edit_log->[0]->revision(99)};
    like($@, qr/read-only/, 'immutable edit');
};
subtest 'authorization and fatal whole-document rollback' => sub {
    for my $case (
        [sub {edit($_[0], 0, 1, 'x', revision => 0)},      qr/Stale/],
        [sub {edit($_[0], 0, 1, 'x', rule_id => 'MD010')}, qr/authorized/],
        [sub {edit($_[0], 2, 3, 'x')},                     qr/boundary/],
        [sub {edit($_[0], 0, 99, 'x')},                    qr/bounds|range/],
    ) {
        my $d = doc(encode('UTF-8', "a\x{e4}\n"));
        eval {
            fix($d,
                sub {
                    $d->apply_edit(edit($d, 0, 1, 'b'));
                    $d->apply_edit($case->[0]->($d));
                }
            );
        };
        like($@, $case->[1], 'invalid edit fatal');
        is($d->bytes,    $d->original_bytes, 'whole-document rollback');
        is($d->revision, 0,                  'rollback revision');
        is_deeply($d->edit_log, [], 'rollback log');
    }
    my $unauthorized = doc('abc');
    eval {$unauthorized->apply_edit(edit($unauthorized, 0, 1, 'x'))};
    like($@, qr/authorized/, 'standalone edit rejected');
    for my $extra ({operation => 'check'}, {policy => 'warn'}, {policy => 'error'},
        {policy => 'off'}) {
        eval {
            fix($unauthorized, sub {$unauthorized->apply_edit(edit($unauthorized, 0, 1, 'x'))},
                %$extra);
        };
        like($@, qr/authorized/, 'only active tidy fix context');
    }
    my $fatal = doc("x\n");
    {
        my $base          = Markdown::Tidy::Document->can('analyze');
        my $analyze_patch = patch_package(
            'Markdown::Tidy::Document',
            'analyze',
            'replace',
            sub {
                my ($self, %args) = @_;
                die 'scanner limitation' if $args{bytes} =~ /bad/;
                $base->($self, %args);
            }
        );
        eval {
            fix($fatal,
                sub {
                    $fatal->apply_edit(edit($fatal, 0, 1, 'good'));
                    $fatal->apply_edit(edit($fatal, 0, 4, 'bad'));
                }
            );
        };
        like($@, qr/scanner limitation/, 'fatal refreshed Base analysis propagated');
    }
    is($fatal->bytes,    "x\n", 'analysis failure rolls all edits back');
    is($fatal->revision, 0,     'analysis rollback revision');
};
subtest 'undone history and deterministic unified diff' => sub {
    my $undo = doc('x');
    fix($undo,
        sub {$undo->apply_edit(edit($undo, 0, 1, 'y')); $undo->apply_edit(edit($undo, 0, 1, 'x'))});
    is(scalar @{$undo->edit_log}, 2, 'undone edits kept');
    is( Markdown::Tidy::Edits->new->diff(original => $undo->original_bytes, output => $undo->bytes),
        '',
        'identical final diff empty despite history'
    );
    for my $case (
        ["a\n", "b\n", "--- original\n+++ output\n@@ -1 +1 @@\n-a\n+b\n"],
        ['',    "x\n", "--- original\n+++ output\n@@ -0,0 +1 @@\n+x\n"],
        ["x\n", '',    "--- original\n+++ output\n@@ -1 +0,0 @@\n-x\n"],
        [   'a',
            'b',
            "--- original\n+++ output\n@@ -1 +1 @@\n-a\n\\ No newline at end of file\n+b\n\\ No newline at end of file\n"
        ],
        [   "a\r\nb\r",
            "a\nb\r",
            "--- original\n+++ output\n@@ -1,2 +1,2 @@\n-a\r\n+a\n b\r\n\\ No newline at end of file\n"
        ],
        ["a\nb\na\n", "a\na\nb\n", "--- original\n+++ output\n@@ -1,3 +1,3 @@\n a\n+a\n b\n-a\n"],
        ["x\na\n",    "a\na\n",    "--- original\n+++ output\n@@ -1,2 +1,2 @@\n-x\n a\n+a\n"],
        ["a\na\n",    "a\n",       "--- original\n+++ output\n@@ -1,2 +1 @@\n a\n-a\n"],
    ) {
        is(Markdown::Tidy::Edits->new->diff(original => $case->[0], output => $case->[1]),
            $case->[2], 'exact deterministic diff');
    }
};
subtest 'block splits, same-offset insertions and EOF' => sub {
    my $split = doc("a\n\nb\n");
    fix($split,
        sub {
            $split->apply_edit(edit($split, 2, 3, ''));
            is(scalar @{$split->blocks}, 1, 'deletion merges blocks');
            $split->apply_edit(edit($split, 2, 2, "\n"));
            is(scalar @{$split->blocks}, 3, 'insertion splits blocks');
            $split->apply_edit(edit($split, 2, 2, "\n"));
            is(scalar @{$split->blocks}, 4, 'same current offset sequential insertion');
            my $end = length($split->bytes);
            $split->apply_edit(edit($split, $end, $end, 'EOF'));
            like($split->bytes, qr/EOF\z/, 'EOF insertion');
        }
    );
    eval {
        Markdown::Tidy::Edit->new(
            rule_id     => 'MD009',
            revision    => 0,
            start_byte  => 0,
            end_byte    => 0,
            replacement => "\xff",
            reason      => 'bad'
        );
    };
    like($@, qr/UTF-8/, 'invalid replacement bytes rejected');
};
# Independent dense oracle: deliberately small inputs only. Greedily enumerate
# viable matching pairs in source/output order, as required by the contract.
sub dense_matches {
    my ($a, $b) = @_;
    my ($n, $m) = (scalar @$a, scalar @$b);
    my @length;
    $length[$n] = [(0) x ($m + 1)];
    for my $i (reverse 0 .. $n - 1) {
        $length[$i][$m] = 0;
        for my $j (reverse 0 .. $m - 1) {
            $length[$i][$j] =
                  $a->[$i] eq $b->[$j]                      ? 1 + $length[$i + 1][$j + 1]
                : $length[$i + 1][$j] > $length[$i][$j + 1] ? $length[$i + 1][$j]
                :                                             $length[$i][$j + 1];
        }
    }
    my ($i, $j, @pairs) = (0, 0);
    while ($i < $n && $j < $m && $length[$i][$j]) {
    PAIR: for my $x ($i .. $n - 1) {
            for my $y ($j .. $m - 1) {
                next
                    unless $a->[$x] eq $b->[$y]
                    && 1 + $length[$x + 1][$y + 1] == $length[$i][$j];
                push @pairs, [$x, $y];
                ($i, $j) = ($x + 1, $y + 1);
                last PAIR;
            }
        }
    }
    return \@pairs;
}

subtest 'linear-space alignment agrees with canonical dense oracle' => sub {
    my @words = ([]);
    my @level = ([]);
    for (1 .. 4) {
        @level = map {
            my $prefix = $_;
            map {[@$prefix, $_]} ("a\n", "b\n")
        } @level;
        push @words, @level;
    }
    my @mismatches;
    for my $a (@words) {
        for my $b (@words) {
            my @actual;
            Markdown::Tidy::Edits::_matches($a, $b, 0, scalar @$a, 0, scalar @$b, \@actual);
            my $expected  = dense_matches($a, $b);
            my $serialize = sub {
                join ';', map {join ',', @$_} @{$_[0]};
            };
            push @mismatches, [$a, $b, \@actual, $expected]
                if $serialize->(\@actual) ne $serialize->($expected);
        }
    }
    is_deeply(\@mismatches, [], 'all 961 binary sequence pairs through length four');
};

subtest 'diff context and hunk boundaries survive alignment changes' => sub {
    my $original = join '', map {"$_\n"} 1 .. 16;
    my $output   = $original;
    $output =~ s/^2\n/TWO\n/m;
    $output =~ s/^10\n/TEN\n/m;
    is( Markdown::Tidy::Edits->new->diff(original => $original, output => $output),
        "--- original\n+++ output\n@@ -1,5 +1,5 @@\n 1\n-2\n+TWO\n 3\n 4\n 5\n"
            . "@@ -7,7 +7,7 @@\n 7\n 8\n 9\n-10\n+TEN\n 11\n 12\n 13\n",
        'seven unchanged records separate hunks with three context records'
    );
    $output = $original;
    $output =~ s/^2\n/TWO\n/m;
    $output =~ s/^9\n/NINE\n/m;
    is( Markdown::Tidy::Edits->new->diff(original => $original, output => $output),
        "--- original\n+++ output\n@@ -1,12 +1,12 @@\n 1\n-2\n+TWO\n"
            . " 3\n 4\n 5\n 6\n 7\n 8\n-9\n+NINE\n 10\n 11\n 12\n",
        'six unchanged records merge adjacent context intervals'
    );
};

subtest 'diff working memory stays bounded for unrelated records' => sub {
    plan skip_all => 'Linux high-water memory accounting unavailable'
        unless $^O eq 'linux' && -r '/proc/self/status';
    # A fresh interpreter avoids a previous test's allocation high-water mark.
    my $program = <<'PERL';
use strict;
use warnings;
use Markdown::Tidy::Edits;
sub peak {
    open my $status, '<', '/proc/self/status' or die $!;
    local $/;
    my $status_text = <$status>;
    $status_text =~ /^VmHWM:\s+(\d+)\s+kB/m or die 'No VmHWM';
    return $1;
}
my $original = join '', map { "old $_\n" } 1 .. 1600;
my $output = join '', map { "new $_\n" } 1 .. 1600;
my $before = peak();
my $diff = Markdown::Tidy::Edits->new->diff(original => $original, output => $output);
die 'Missing diff' unless $diff =~ /^--- original\n\+\+\+ output\n/;
print peak() - $before;
PERL
    open my $child, '-|', $^X, '-Ilib', '-e', $program or die $!;
    my $growth = do {local $/; <$child>};
    close $child;
    is($?, 0, 'fresh diff process completed');
    like($growth, qr/\A\d+\z/, 'reported high-water growth in KiB');
    diag("fresh-process working memory growth: $growth KiB");
    cmp_ok($growth, '<', 32768, '1600 unrelated lines need less than 32 MiB working growth');
};
done_testing;
