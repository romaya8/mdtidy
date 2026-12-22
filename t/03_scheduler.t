use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Markdown::Tidy;
use Markdown::Tidy::Test::Rules;
use Markdown::Tidy::Edit;

sub diagnostic {
    +{  rule       => 'MD001',
        line       => 1,
        column     => 1,
        policy     => 'fix',
        message    => 'Still invalid.',
        correction => {status => 'not-requested', message => undef}
    };
}

sub api {
    my ($rules, @options) = @_;
    Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            registry  => Markdown::Tidy::Test::Rules->new(test_rules => $rules),
            argv      => ['--all=off', @options]
        )->resolve
    );
}

sub edit_to {
    my ($rule, $doc, $replacement) = @_;
    $doc->apply_edit(
        Markdown::Tidy::Edit->new(
            rule_id     => $rule->id,
            revision    => $doc->revision,
            start_byte  => 0,
            end_byte    => length($doc->bytes),
            replacement => $replacement,
            reason      => 'Replace current source.'
        )
    );
}
for my $action ('continue', 'rerun-self', 're-run') {
    subtest "unchanged source stops: $action" => sub {
        my ($tidies, $checks) = (0, 0);
        my $rule = Markdown::Tidy::Test::Rule->new(
            rule_id  => 'MD001',
            on_check => sub {++$checks; [diagnostic()]},
            on_tidy  => sub {++$tidies; +{diagnostics => [], action => $action}}
        );
        my $r = api([$rule], '--MD001=fix')->tidy(source => \'unchanged');
        is($tidies,      1, 'no pointless retry');
        is($checks,      2, 'original and final check');
        is($r->attempts, 1, 'one unchanged attempt');
        ok(!$r->exhausted && !$r->is_valid && !$r->incomplete, 'stalled invalid completion');
        is($r->output,                                 'unchanged',   'source preserved');
        is($r->diagnostics->[0]->correction->{status}, 'unavailable', 'stall is not exhaustion');
    };
}
subtest 'retry routing, deterministic priority order and refreshed views' => sub {
    for my $action ('rerun-self', 're-run') {
        my (@calls, $tries);
        my $first = Markdown::Tidy::Test::Rule->new(
            rule_id => 'MD002',
            prio    => 10,
            on_tidy => sub {push @calls, 'first'; +{diagnostics => []}}
        );
        my $retry = Markdown::Tidy::Test::Rule->new(
            rule_id  => 'MD001',
            prio     => 20,
            on_check => sub {my ($r, %a) = @_; $a{document}->bytes eq 'done' ? [] : [diagnostic()]},
            on_tidy  => sub {
                my ($r, %a) = @_;
                push @calls, 'retry';
                my $doc = $a{document};
                edit_to($r, $doc, ++$tries == 1 ? 'intermediate' : 'done');
                is($doc->blocks->[0]->bytes, $doc->bytes, 'views refreshed before next read');
                +{diagnostics => [], action => $tries == 1 ? $action : 'continue'};
            }
        );
        my $last = Markdown::Tidy::Test::Rule->new(
            rule_id => 'MD003',
            prio    => 30,
            on_tidy => sub {push @calls, 'last'; +{diagnostics => []}}
        );
        my $r = api([$last, $retry, $first], '--all=fix')->tidy(source => \'start');
        is_deeply(
            \@calls,
            $action eq 'rerun-self'
            ? ['first', 'retry', 'retry', 'last']
            : ['first', 'retry', 'first', 'retry', 'last'],
            'restart at correct rule'
        );
        ok($r->is_valid && !$r->exhausted, 'retry converges normally');
        is($r->attempts, 2, 'self and full retries share attempts');
        is_deeply([map {$_->revision} @{$r->edit_log}], [0, 1], 'history spans retry revisions');
    }
};
subtest 'oscillation and edits undone retain history and exhaust' => sub {
    my $calls = 0;
    my $rule  = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {[diagnostic()]},
        on_tidy  => sub {
            my ($r, %a) = @_;
            ++$calls;
            edit_to($r, $a{document}, $a{document}->bytes eq 'A' ? 'B' : 'A');
            +{diagnostics => []};
        }
    );
    my $out = 'sentinel';
    my $r   = api([$rule], '--MD001=fix')->tidy(source => \'A', destination => \$out);
    is($calls, 10, 'no early cycle detector');
    ok($r->exhausted && !$r->changed, 'restored original bytes still exhausted');
    is($r->diff,               '',  'no final textual difference');
    is(scalar @{$r->edit_log}, 10,  'undone changes remain attributed');
    is($out,                   'A', 'normal exhausted output may be written');
};
subtest 'post-check can finish on attempt ten; warnings do not force retries' => sub {
    my $calls = 0;
    my $rule  = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {$calls == 10 ? [] : [diagnostic()]},
        on_tidy  => sub {
            my ($r, %a) = @_;
            edit_to($r, $a{document}, 'text' . ++$calls);
            +{diagnostics => [], action => 'rerun-self'};
        }
    );
    my $r = api([$rule], '--MD001=fix')->tidy(source => \'text');
    is($r->attempts, 10, 'attempt ten post-checked');
    ok($r->is_valid && !$r->exhausted, 'converged at boundary');
    my $warn = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {[diagnostic()]},
        on_tidy  => sub {die 'warning must not tidy'}
    );
    my $w = api([$warn], '--MD001=warn')->tidy(source => \'text');
    ok($w->is_valid && $w->has_warnings, 'warnings remain valid');
    is($w->attempts,                               1, 'warnings do not consume retries');
    is($w->diagnostics->[0]->correction->{status}, 'not-permitted', 'warning correction status');
};
subtest 'unknown action is fatal and rolls back' => sub {
    my $doc;
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id => 'MD001',
        on_tidy => sub {
            my ($r, %a) = @_;
            $doc = $a{document};
            edit_to($r, $doc, 'tentative');
            +{diagnostics => [], action => 'unknown'};
        }
    );
    my $out = 'sentinel';
    eval {api([$rule], '--MD001=fix')->tidy(source => \'original', destination => \$out)};
    like($@, qr/MD001.*action/s, 'invalid scheduler contract throws with rule context');
    is($out,        'sentinel', 'fatal output not assigned');
    is($doc->bytes, 'original', 'fatal changes rolled back');
};
subtest 'malformed tidy findings are contract errors' => sub {
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id => 'MD001',
        on_tidy => sub {+{diagnostics => [undef]}}
    );
    eval {api([$rule], '--MD001=fix')->tidy(source => \'original')};
    like($@, qr/MD001.*diagnostic/s, 'invalid tidy diagnostic not discarded silently');
};
subtest 'tidy-only unavailable reasons belong to their current revision' => sub {
    for my $later_edits (0, 1) {
        my $rule = Markdown::Tidy::Test::Rule->new(
            rule_id  => 'MD001',
            on_check => sub {[diagnostic()]},
            on_tidy  => sub {
                my $d = diagnostic();
                $d->{correction} = {status => 'unavailable', message => 'Intent is unknown.'};
                +{diagnostics => [$d]};
            }
        );
        my $later = Markdown::Tidy::Test::Rule->new(
            rule_id => 'MD002',
            on_tidy => sub {
                my ($r, %a) = @_;
                edit_to($r, $a{document}, $a{document}->bytes eq 'A' ? 'B' : 'A') if $later_edits;
                +{diagnostics => []};
            }
        );
        my $r = api([$rule, $later], '--all=fix')->tidy(source => \'A');
        is($r->diagnostics_before->[0]->correction->{status},
            'not-requested', 'original findings remain checks');
        is_deeply(
            $r->diagnostics->[0]->correction,
            $later_edits ? {status => 'exhausted', message => undef}
            : {status => 'unavailable', message => 'Intent is unknown.'},
            $later_edits ? 'later byte change invalidates old explanation'
            : 'current tidy-only reason retained'
        );
        is($r->attempts, $later_edits ? 10 : 1, 'only byte changes permit retries');
    }
};
subtest 'error policies do not force retries when fixable violations are absent' => sub {
    my $error_checks = 0;
    my $fix_tidies   = 0;
    my $rule_fix     = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {[]},
        on_tidy  => sub {++$fix_tidies; +{diagnostics => []}}
    );
    my $rule_err = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD002',
        on_check => sub {
            ++$error_checks;
            [
                {   rule       => 'MD002',
                    line       => 1,
                    column     => 1,
                    policy     => 'error',
                    message    => 'Unfixable error.',
                    correction => {status => 'not-requested', message => undef}
                }
            ];
        },
        on_tidy => sub {die 'error rule must not tidy'}
    );
    my $r = api([$rule_fix, $rule_err], '--MD001=fix', '--MD002=error')->tidy(source => \'text');
    is($r->attempts, 1, 'error policy does not consume retry attempts');
    ok(!$r->exhausted, 'result is not exhausted');
    ok(!$r->is_valid,  'document is invalid due to error policy');
    is($r->diagnostics->[0]->correction->{status}, 'not-permitted', 'error correction status');
    is($error_checks, 2, 'error check called only for initial and post-check, not in tidy loop');
};
subtest 'non-fixing rules return valid continue action under fix policy' => sub {
    my %inputs = (
        MD011 => "(text)[https://example.com]\n",
        MD028 => "> a\n\n> b\n",
        MD032 => "text\n- item\n",
        MD034 => "See https://example.com here.\n",
        MD036 => "**Not a header**\n\nParagraph.\n",
        MD037 => "Some * bold * here.\n",
        MD038 => "Some ` code ` here.\n",
        MD039 => "Some [ link ](https://example.com) here.\n",
    );
    for my $id (sort keys %inputs) {
        my $app = Markdown::Tidy->new(
            config => Markdown::Tidy::Config->new(
                noprofile => 1,
                argv      => ['--all=off', "--$id=fix"]
            )->resolve
        );
        my $source = $inputs{$id};
        my $r      = eval {$app->tidy(source => \$source)};
        ok($r, "$id runs tidy under fix policy without throwing scheduler action error")
            or do {diag $@; next};
        is($r->diagnostics->[0]->correction->{status},
            'unavailable', "$id reports correction unavailable");
    }
};
subtest 'no-op restart does not starve later fixes' => sub {
    for my $action ('rerun-self', 're-run') {
        my $requester = Markdown::Tidy::Test::Rule->new(
            rule_id  => 'MD001',
            on_check => sub {[diagnostic()]},
            on_tidy  => sub {+{diagnostics => [], action => $action}}
        );
        my $later = Markdown::Tidy::Test::Rule->new(
            rule_id => 'MD002',
            on_tidy => sub {
                my ($r, %a) = @_;
                edit_to($r, $a{document}, 'fixed');
                +{diagnostics => []};
            }
        );
        my $r = api([$requester, $later], '--all=fix')->tidy(source => \'original');
        is($r->output,   'fixed', "$action permits later fixes");
        is($r->attempts, 2,       'productive pass followed by one stalled pass');
        ok(!$r->exhausted, 'stall does not exhaust');
    }
};
subtest 'net unchanged pass stops even with edit history' => sub {
    my @rules = map {
        my ($id, $replacement) = @$_;
        Markdown::Tidy::Test::Rule->new(
            rule_id  => $id,
            on_check => sub {$id eq 'MD001' ? [diagnostic()] : []},
            on_tidy  => sub {
                my ($r, %a) = @_;
                edit_to($r, $a{document}, $replacement);
                +{diagnostics => []};
            }
        );
    } (['MD001', 'B'], ['MD002', 'A']);
    my $r = api(\@rules, '--all=fix')->tidy(source => \'A');
    is($r->attempts,           1, 'net unchanged pass stops');
    is(scalar @{$r->edit_log}, 2, 'both changes retained in history');
    ok(!$r->changed && !$r->exhausted, 'unchanged result is not exhausted');
};
done_testing;
