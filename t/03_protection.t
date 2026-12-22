use strict;
use warnings;
use Test::More;
use Path::Tiny qw(path);
use File::Find qw(find);
use Encode qw(decode FB_CROAK);
use JSON::PP;
use Markdown::Tidy;

my @cases;
find({no_chdir => 1, wanted => sub {
    push @cases, path($_) if -f $_ && /\.md\z/ && !/\.targets\//;
}}, 't/fixtures/rules');
subtest 'engine shielding across the existing rule corpus' => sub {
    my %covered;
    for my $file (sort @cases) {
        my ($id) = $file->basename =~ /^(MD\d+)_/;
        next if !$id || $id eq 'MD302' || $id eq 'MD308';
        my $input = $file->slurp_raw;
        next unless eval {my $copy = $input; decode('UTF-8', $copy, FB_CROAK); 1};
        next if $input =~ /prettier-ignore-(?:start|end)/;
        $covered{$id} = 1;
        my $bytes = "# Outside\n\n<!-- prettier-ignore-start -->\n$input"
            . ($input =~ /[\r\n]\z/ ? '' : "\n")
            . "<!-- prettier-ignore-end -->\n\n## After\n";
        for my $policy (qw(error fix)) {
            my $config = Markdown::Tidy::Config->new(profile => "$file.options",
                argv => ['--all=off', "--$id=$policy"])->resolve;
            my $engine = Markdown::Tidy->new(config => $config);
            for my $operation (qw(check tidy)) {
                my $result = eval {$engine->$operation(source => \$bytes)};
                ok($result, "$file $policy $operation returns result") or do {diag $@; next};
                is($result->output, $bytes, 'protected input and valid outside bytes preserved');
                my @inside = grep {defined($_->line) && $_->line >= 3
                    && $_->line <= 4 + (() = $input =~ /\r\n|\r|\n/g) + ($input !~ /[\r\n]\z/)}
                    @{$result->diagnostics};
                is_deeply([map {$_->as_hash} @inside], [], 'no protected diagnostics');
            }
        }
    }
    my $catalog = Markdown::Tidy::Config->new(noprofile => 1)->registry->catalog;
    is_deeply([sort keys %covered], [sort grep {!/\AMD30[28]\z/} keys %$catalog],
        'all ordinary rules exercised; byte gate and marker errors have dedicated coverage');
};
subtest 'opaque payload does not change outside semantics' => sub {
    my $start = '<!-- prettier-ignore-start -->';
    my $end = '<!-- prettier-ignore-end -->';
    for my $case (
        ['MD041', "$start\nhidden\n$end\n\noutside\n", [5]],
        ['MD040', "$start\n```\n$end\n\n```\nx\n```\n", [5]],
        ['MD031', "$start\n```\n$end\n```md\nx\n```\n", [4]],
        ['MD001', "# Outside\n\n$start\n#### hidden\n$end\n\n## After\n", []],
        ['MD025', "$start\n# Hidden\n$end\n\n# Outside\n", []],
        ['MD305', "# Outside\n\n$start\n# Hidden\n[ignored][ref]\n$end\n\n[link](#hidden)\n[ref]: #absent\n", []],
        ['MD305', "# Outside\n\n$start\n```\npayload\n$end\n\n## After\n[link](#after)\n", []],
        ['MD013', "# Outside\n\n$start\n<!-- unclosed payload comment\n$end\n\nThis ordinary outside paragraph should wrap because it has many many words.\n", [7]],
    ) {
        my ($id, $bytes, $expected) = @$case;
        my $engine = Markdown::Tidy->new(config => Markdown::Tidy::Config->new(
            noprofile => 1, argv => ['--all=off', "--$id=error", '--MD013-line-length=40'])->resolve);
        is_deeply([map {$_->line} @{$engine->check(source => \$bytes)->diagnostics}],
            $expected, "$id observes outside context without payload leakage");
    }
};
subtest 'source positions and JSON history use real bytes after outside wrapping' => sub {
    my $region = "<!-- prettier-ignore-start -->\r\n# Private  \r\n<!-- prettier-ignore-end -->\r\n";
    my $bytes = "# Outside\n\nThis is an outside paragraph with enough ordinary words to wrap onto several lines.\n\n"
        . $region . "\n```\nx\n```\n";
    my $engine = Markdown::Tidy->new(config => Markdown::Tidy::Config->new(
        noprofile => 1, argv => [qw(--all=off --MD013=fix --MD013-line-length=35 --MD040=error)]
    )->resolve);
    my $result = $engine->tidy(source => \$bytes);
    ok($result->changed, 'outside paragraph wrapped');
    like($result->output, qr/\Q$region\E/, 'exact protected slice retained');
    my @before = grep {$_->rule eq 'MD040'} @{$result->diagnostics_before};
    my @after = grep {$_->rule eq 'MD040'} @{$result->diagnostics};
    is($before[0]->line, 9, 'before location uses original physical lines');
    my $prefix = substr($result->output, 0, index($result->output, "```\n"));
    is($after[0]->line, 1 + (() = $prefix =~ /\r\n|\r|\n/g),
        'after location uses final physical lines');
    my $projection = JSON::PP->new->decode(JSON::PP->new->encode($result->as_hash));
    my $replayed = $bytes;
    for my $edit (@{$projection->{edit_log}}) {
        substr($replayed, $edit->{start_byte}, $edit->{end_byte} - $edit->{start_byte},
            $edit->{replacement});
    }
    is($replayed, $result->output, 'JSON edits replay against real source bytes');
};
done_testing;
