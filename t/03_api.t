use strict;
use warnings;
use Test::More;
use Monkey::Patch::Action qw(patch_package);
use File::Temp            qw(tempdir);
use JSON::PP;
use Markdown::Tidy;
use Markdown::Tidy::Config;
use lib 't/lib';
use Markdown::Tidy::Test::Rules;
use Markdown::Tidy::Edit;
use IO::Any;

sub formatter {
    my (@options) = @_;
    Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            argv      => ['--all=off', @options]
        )->resolve
    );
}
my $api = eval {formatter()};
ok($api, 'construct public API') or diag $@;
SKIP: {
    skip 'API unavailable', 1 unless $api;
    subtest 'all-off source snapshots and Result metadata' => sub {
        my $source = "hello\r\n";
        my $check  = $api->check(source => \$source);
        isa_ok($check, 'Markdown::Tidy::Result');
        is($check->output, $source, 'check preserves raw source');
        is_deeply(
            $check->as_hash,
            {   is_valid     => JSON::PP::true,
                has_warnings => JSON::PP::false,
                changed      => JSON::PP::false,
                attempts     => 0,
                exhausted    => JSON::PP::false,
                incomplete   => JSON::PP::false,
                edit_log     => [],
                diff         => ''
            },
            'exact check metadata and JSON types'
        );
        my $destination = 'sentinel';
        my $tidy        = $api->tidy(source => \$source, destination => \$destination);
        is($destination,    $source, 'successful final scalar write');
        is($tidy->attempts, 1,       'tidy has one attempt even without enabled fixers');
        is_deeply($tidy->diagnostics,        [], 'no ordinary findings');
        is_deeply($tidy->diagnostics_before, [], 'no original findings');
        $source = 'later';
        is($check->output, "hello\r\n", 'Result retains independent snapshot');
        my $hash = $check->as_hash;
        $hash->{edit_log}[0] = 'forged';
        is_deeply($check->edit_log, [], 'metadata cannot change history');
    };
}
subtest 'invalid bytes stop before Base under every policy' => sub {
    for my $policy (qw(off warn error fix)) {
        my $api           = formatter("--MD302=$policy");
        my $source        = "a\xc3\xa4\xff\n";
        my $destination   = 'sentinel';
        my $called        = 0;
        my $analyze_patch = patch_package('Markdown::Tidy::Document', 'analyze', 'replace',
            sub {++$called; die 'Base must not run'});
        for my $method (qw(check tidy)) {
            my $r = eval {
                $api->$method(
                    source => \$source,
                    $method eq 'tidy' ? (destination => \$destination) : ()
                );
            };
            ok($r, "$method returns incomplete Result under $policy") or do {diag $@; next};
            ok($r->incomplete && !$r->is_valid && !$r->changed, 'incomplete/invalid/unchanged');
            is($r->output,               $source, 'original invalid bytes retained');
            is($r->attempts,             0,       'no correction attempts');
            is($r->has_warnings ? 1 : 0, $policy eq 'warn' ? 1 : 0, 'warning semantics');
            is_deeply($r->edit_log, [], 'no history');
            is($r->diff, '', 'no diff');
            my $d = $r->diagnostics;
            is(scalar @$d, $policy eq 'off' ? 0 : 1, 'off suppresses diagnostic');
            next unless @$d;
            my $h = $d->[0]->as_hash;
            is_deeply(
                [@{$h}{qw(rule line column byte_offset policy message)}],
                ['MD302', undef, undef, 3, $policy, 'Invalid UTF-8 input.'],
                'exact byte finding'
            );
            is( $h->{correction}{status},
                $method eq 'check' ? 'not-requested'
                : $policy eq 'fix' ? 'unavailable'
                : 'not-permitted',
                'correction state'
            );
            $h->{message} = 'forged';
            is($d->[0]->as_hash->{message}, 'Invalid UTF-8 input.', 'defensive projection');
            eval {$d->[0]->policy('off')};
            ok($@, 'diagnostic is read-only');
        }
        is($called,      0,          'no Base analysis');
        is($destination, 'sentinel', 'no incomplete scalar write');
    }
};
subtest 'validate arguments and pending availability before I/O' => sub {
    my $source = 'text';
    for my $args (
        {},
        {source => \$source, unknown     => 1},
        {source => \$source, destination => \$source},
        {source => *STDIN{IO}}
    ) {
        eval {$api->check(%$args)};
        like($@, qr/Usage:.*(?:source|argument|destination|handle)/i, 'usage rejection');
    }
    {
        no warnings 'redefine';
        my $orig = \&Markdown::Tidy::Rule::MD307::metadata;
        local *Markdown::Tidy::Rule::MD307::metadata = sub {
            my $m = $orig->(@_);
            return {%$m, implementation_status => 'pending'};
        };
        my $defaults =
            Markdown::Tidy->new(config =>
                Markdown::Tidy::Config->new(noprofile => 1, argv => ['--MD307=error'])->resolve);
        eval {$defaults->check(source => '/does/not/exist')};
        like($@, qr/Usage:.*pending.*MD307/i, 'pending rules fail before file read');
    }
};

sub finding {
    +{  rule       => 'MD001',
        line       => 1,
        column     => 1,
        policy     => 'fix',
        message    => 'Replace bad.',
        correction => {status => 'not-requested', message => undef}
    };
}
subtest 'ordinary check/tidy isolation and fatal rollback' => sub {
    my ($doc, @seen);
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {
            my ($self, %a) = @_;
            push @seen, $a{document}->bytes;
            $a{document}->bytes eq 'bad' ? [finding()] : [];
        },
        on_tidy => sub {
            my ($self, %a) = @_;
            $doc = $a{document};
            $doc->apply_edit(
                Markdown::Tidy::Edit->new(
                    rule_id     => 'MD001',
                    revision    => $doc->revision,
                    start_byte  => 0,
                    end_byte    => 3,
                    replacement => 'good',
                    reason      => 'Replace current text.'
                )
            );
            return {diagnostics => [], action => 'continue'};
        }
    );
    my $registry = Markdown::Tidy::Test::Rules->new(test_rules => [$rule]);
    my $api      = Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            registry  => $registry,
            noprofile => 1,
            argv      => ['--all=off', '--MD001=fix']
        )->resolve
    );
    my $source = 'bad';
    my $c      = $api->check(source => \$source);
    ok(!$c->is_valid && !$c->changed, 'check reports without correcting');
    my $r = $api->tidy(source => \$source);
    is($r->output, 'good', 'fix output');
    is($source,    'bad',  'source remains immutable without destination');
    ok($r->is_valid && $r->changed, 'final validity follows corrected snapshot');
    is(scalar @{$r->edit_log}, 1, 'applied history');
    like($r->diff, qr/^-bad\n.*\+good\n/ms, 'original-to-output diff');
    is($r->diagnostics_before->[0] ? $r->diagnostics_before->[0]->correction->{status} : undef,
        'not-requested', 'original finding retained');
    is_deeply($r->diagnostics, [], 'corrected finding gone');
    ok(grep($_ eq 'good', @seen), 'post-check sees current source');
    my $dest       = 'sentinel';
    my $tidy_patch = patch_package(
        'Markdown::Tidy::Test::Rule',
        'tidy',
        'replace',
        sub {
            my ($self, %a) = @_;
            $doc = $a{document};
            $doc->apply_edit(
                Markdown::Tidy::Edit->new(
                    rule_id     => 'MD001',
                    revision    => 0,
                    start_byte  => 0,
                    end_byte    => 3,
                    replacement => 'tentative',
                    reason      => 'Temporary edit.'
                )
            );
            die 'simulated rule failure';
        }
    );
    eval {$api->tidy(source => \$source, destination => \$dest)};
    like($@, qr/tidy.*MD001.*simulated rule failure/s, 'fatal context');
    is($dest,       'sentinel', 'fatal analysis writes nothing');
    is($doc->bytes, 'bad',      'tentative document rolled back');
    is_deeply($doc->edit_log, [], 'tentative log discarded');
};
subtest 'file snapshots and incomplete destination preservation' => sub {
    my $dir = tempdir(CLEANUP => 1);
    for my $policy (qw(off warn error fix)) {
        my $api = formatter("--MD302=$policy");
        IO::Any->spew(["$dir/in.md"],  "a\xff");
        IO::Any->spew(["$dir/out.md"], 'sentinel');
        for my $dest ("$dir/out.md", "$dir/absent-$policy.md") {
            my $r = eval {$api->tidy(source => ["$dir/in.md"], destination => [$dest])};
            ok($r && $r->incomplete, 'file invalid bytes produce incomplete Result') or diag $@;
        }
        is(IO::Any->slurp(["$dir/out.md"]), 'sentinel', 'existing file preserved');
        ok(!-e "$dir/absent-$policy.md", 'absent file not created');
        is(IO::Any->slurp(["$dir/in.md"]), "a\xff", 'source file preserved');
    }
    IO::Any->spew(["$dir/in.md"], "ok\r\n");
    my $r = eval {$api->tidy(source => ["$dir/in.md"], destination => ["$dir/out.md"])};
    ok($r && $r->is_valid, 'valid file can be processed') or diag $@;
    is(IO::Any->slurp(["$dir/out.md"]), "ok\r\n", 'file destination receives unchanged bytes');
};
subtest 'malformed gate and diagnostic contracts are fatal' => sub {
    for my $bad (
        {},
        {valid_utf8 => 0, byte_offset => -1},
        {valid_utf8 => 1, byte_offset =>  0},
        {valid_utf8 => 0, byte_offset => 100},
        {valid_utf8 => 1, byte_offset => undef, extra => 1}
    ) {
        my $check_patch =
            patch_package('Markdown::Tidy::Rule::MD302', 'check', 'replace', sub {$bad});
        eval {formatter()->check(source => \'valid')};
        like(
            $@,
            qr/MD302.*(?:contract|payload|offset)/i,
            'malformed gate is not incomplete success'
        );
    }
    for my $change (
        sub {$_[0]{line}       = 0},
        sub {$_[0]{column}     = -1},
        sub {$_[0]{message}    = ''},
        sub {$_[0]{rule}       = 'MD999'},
        sub {$_[0]{extra}      = 1},
        sub {$_[0]{correction} = {status => 'unavailable', message => undef}},
        sub {$_[0]{correction} = {status => 'unknown',     message => undef}}
    ) {
        my $rule = Markdown::Tidy::Test::Rule->new(
            rule_id  => 'MD001',
            on_check => sub {
                my $d = finding();
                $change->($d);
                [$d];
            }
        );
        my $api = Markdown::Tidy->new(
            config => Markdown::Tidy::Config->new(
                noprofile => 1,
                registry  => Markdown::Tidy::Test::Rules->new(test_rules => [$rule]),
                argv      => ['--MD001=error']
            )->resolve
        );
        eval {$api->check(source => \'text')};
        like($@, qr/MD001.*diagnostic/is, 'bad diagnostic is fatal with rule context');
    }
};
subtest 'mandatory byte gate availability is checked before source I/O' => sub {
    my $catalog       = Markdown::Tidy::Rules->can('_build_catalog');
    my $catalog_patch = patch_package(
        'Markdown::Tidy::Rules',
        '_build_catalog',
        'replace',
        sub {
            my $rules = $catalog->(@_);
            delete $rules->{MD302};
            $rules;
        }
    );
    my $api = formatter();
    eval {$api->check(source => '/does/not/exist')};
    like($@, qr/MD302.*(?:missing|required|ready)/i, 'absent gate rejected before input read');
};
subtest 'diagnostic locations serialize as JSON integers' => sub {
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {
            my $d = finding();
            $d->{line}   = '1';
            $d->{column} = '2';
            [$d];
        }
    );
    my $api = Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            registry  => Markdown::Tidy::Test::Rules->new(test_rules => [$rule]),
            argv      => ['--MD001=error']
        )->resolve
    );
    my $diagnostic = $api->check(source => \'text')->diagnostics->[0]->as_hash;
    my $json       = JSON::PP->new->canonical->encode($diagnostic);
    like($json, qr/"line":1(?:,|\})/,   'line is JSON integer');
    like($json, qr/"column":2(?:,|\})/, 'column is JSON integer');
};
subtest 'unbreakable MD013 code and links are informational under every policy' => sub {
    my $source =
          "```text\nlong code cannot be wrapped safely\n```\n\n"
        . "    indented code cannot be wrapped safely\n\n"
        . "[long label](https://example.com/a-very-long-path)\n\n"
        . "`long code span with internal spaces`\n";
    for my $policy (qw(fix error warn off)) {
        my $app = formatter("--MD013=$policy", '--MD013-line-length=20');
        for my $method (qw(check tidy)) {
            my $r = $app->$method(source => \$source);
            ok($r->is_valid && !$r->has_warnings, "$method $policy: info is valid and not warning");
            is($r->output,   $source,                    'unbreakable constructs preserved');
            is($r->attempts, $method eq 'check' ? 0 : 1, 'info does not force retries');
            my $diagnostics = $r->diagnostics;
            is(scalar @$diagnostics, $policy eq 'off' ? 0 : 4, 'configured applicability');
            for my $d (@$diagnostics) {
                is_deeply(
                    [$d->informational, $d->as_hash->{informational},
                        $d->policy, $d->correction->{status}],
                    [1, JSON::PP::true, $policy, 'not-requested'],
                    'info preserves policy and serializes without requesting correction'
                );
            }
        }
    }
    my $prose = "ordinary prose is too long and must still wrap\n";
    my $r     = formatter('--MD013=fix', '--MD013-line-length=20')->tidy(source => \$prose);
    ok($r->is_valid && $r->changed, 'ordinary prose remains actionable');
    my $containers = "paragraph\n    overlong indented paragraph continuation\n\n"
        . "- item\n\n      overlong nested literal code block\n";
    my $checked = formatter('--MD013=fix', '--MD013-line-length=20')->check(source => \$containers);
    is_deeply(
        [map {[$_->line, $_->informational ? 1 : 0]} @{$checked->diagnostics}],
        [[2, 0], [6, 1]],
        'indentation distinguishes paragraph continuation from nested code'
    );
    my $brackets = "[ordinary prose contains several words and no reference definition]\n";
    my $ordinary = formatter('--MD013=error', '--MD013-line-length=20')
        ->check(source => \$brackets);
    ok(!$ordinary->is_valid && !$ordinary->diagnostics->[0]->informational,
        'plain bracketed prose is actionable');
    my $reference = "[long reference label][ref]\n\n[ref]: x\n";
    my $linked = formatter('--MD013=error', '--MD013-line-length=20')
        ->check(source => \$reference);
    ok($linked->is_valid && $linked->diagnostics->[0]->informational,
        'a defined reference link remains informational');
    my $missing = "[long reference label][missing]\n";
    my $unlinked = formatter('--MD013=error', '--MD013-line-length=20')
        ->check(source => \$missing);
    ok(!$unlinked->is_valid, 'undefined reference syntax is not silently exempted');
    for my $protected ("<!--\n[ref]: x\n-->\n", "---\n[ref]: x\n---\n",
        "<div>\n[ref]: x\n</div>\n") {
        my $hidden = $protected . "\n[long reference label][ref]\n";
        my $unlinked = formatter('--MD013=error', '--MD013-line-length=20')
            ->check(source => \$hidden);
        ok(!$unlinked->is_valid, 'protected text does not define a reference link');
    }
    my $quote = "- item\n\n>     this is an overlong literal code block\n";
    my $literal = formatter('--MD013=error', '--MD013-line-length=20')
        ->check(source => \$quote);
    ok($literal->is_valid && $literal->diagnostics->[0]->informational,
        'a new blockquote does not inherit outer list indentation');
};
done_testing;
