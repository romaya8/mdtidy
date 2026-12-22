use strict;
use warnings;
use Test::More;
use lib 'lib';
use File::Find qw(find);
use Path::Tiny qw(path);
use Markdown::Tidy::Config;

ok(eval {require Markdown::Tidy::Rules; 1}, 'Markdown::Tidy::Rules loads')
    or BAIL_OUT('Cannot load Markdown::Tidy::Rules');

my $rules_obj = Markdown::Tidy::Rules->new;
my $catalog   = $rules_obj->catalog;

subtest 'all 47 rules have ready implementation status' => sub {
    is(scalar keys %$catalog, 47, 'catalog contains exactly 47 rules');
    for my $id (sort keys %$catalog) {
        my $rule = $catalog->{$id};
        is($rule->implementation_status, 'ready', "rule $id status is ready");
    }
};

subtest 'fixture options cover every catalog rule' => sub {
    my @inputs;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                if (-d $_ && /\.md\.targets\z/) {$File::Find::prune = 1; return}
                push @inputs, $_ if -f $_ && /\.md\z/;
            }
        },
        't/fixtures/rules'
    );
    ok(@inputs > 0, 'fixture cases discovered');
    my %rules_exercised;
    for my $file (sort @inputs) {
        my $config = eval {Markdown::Tidy::Config->new(profile => "$file.options")->resolve};
        ok($config, "fixture options resolve: $file") or do {diag $@; next};
        for my $id (keys %$catalog) {
            $rules_exercised{$id}++ if $config->policy_for($id) ne 'off';
        }
    }

    subtest 'all 47 catalog rules exercised across fixture catalog' => sub {
        for my $id (sort keys %$catalog) {
            ok($rules_exercised{$id}, "rule $id is exercised in fixtures");
        }
    };
};

done_testing;

