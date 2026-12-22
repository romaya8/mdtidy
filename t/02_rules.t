use strict;
use warnings;
use Test::More;
use Markdown::Tidy::Rule::MD001;

ok(eval {require Markdown::Tidy::Rules; 1}, 'registry loads')
    or BAIL_OUT('registry not implemented');
subtest 'real lazy catalog and defensive accessors' => sub {
    my $registry = Markdown::Tidy::Rules->new;
    my $catalog  = $registry->catalog;
    is(scalar keys %$catalog, 47, 'discovers all classes');
    is_deeply([map {$_->id} @{$registry->ordered}], [sort keys %$catalog], 'ID tie breaker');
    $catalog->{fake} = 1;
    ok(!exists $registry->catalog->{fake}, 'defensive catalog');
    is($registry->catalog->{MD001}, $catalog->{MD001}, 'retains objects');
};
{

    package TestLoader;
    sub new {bless {names => $_[1], loads => [], finds => 0}, $_[0]}

    sub find_modules {
        $_[0]{finds}++;
        die 'namespace' unless $_[1] eq 'Markdown::Tidy::Rule';
        @{$_[0]{names}};
    }
    sub load {push @{$_[0]{loads}}, $_[1]; die 'broken load' if $_[1] =~ /999$/}

    package Markdown::Tidy::Rule::MD998;
    use Moose;
    extends 'Markdown::Tidy::Rule';
    our $override = {};
    sub metadata {
        +{  id                    => 'MD998',
            description           => 'test rule',
            implementation_status => 'pending',
            default_policy        => 'error',
            aliases               => [],
            tags                  => [],
            parameters            => {},
            %$override
        };
    }

    package Markdown::Tidy::Rule::MD997;
    use Moose;
    extends 'Markdown::Tidy::Rule::MD998';
    has '+prio' => (default => 1);
    sub metadata {+{%{shift->SUPER::metadata}, id => 'MD997', implementation_status => 'ready'}}
    sub check    {[]}
    sub tidy     {+{diagnostics => [], action => 'continue'}}
}
subtest 'discovery filtering, metadata failures and priority' => sub {
    my $loader = TestLoader->new(
        [   qw(Markdown::Tidy::Rule Markdown::Tidy::Rule::Helper Markdown::Tidy::Rule::MD001::Nested Markdown::Tidy::Rule::MD001)
        ]
    );
    my $lazy = Markdown::Tidy::Rules->new(loader => $loader);
    is($loader->{finds},              0, 'construction is lazy');
    is(scalar keys %{$lazy->catalog}, 1, 'only direct names');
    is_deeply($loader->{loads}, ['Markdown::Tidy::Rule::MD001'], 'filters before loading');
    $lazy->catalog;
    is($loader->{finds}, 1, 'discovery cached');
    for my $case ([[], qr/No.*rules/i], [['Markdown::Tidy::Rule::MD999'], qr/broken load/],) {
        eval {Markdown::Tidy::Rules->new(loader => TestLoader->new($case->[0]))->catalog};
        like($@, $case->[1], 'discovery failure remains fatal');
    }
    {
        local $Markdown::Tidy::Rule::MD998::override = {id => 'MD001'};
        eval {
            Markdown::Tidy::Rules->new(loader =>
                    TestLoader->new(['Markdown::Tidy::Rule::MD001', 'Markdown::Tidy::Rule::MD998']))
                ->catalog;
        };
        like($@, qr/Duplicate rule/, 'duplicate identity rejected');
    }
    for my $override (
        {id                    => 'oops'},
        {implementation_status => 'unknown'},
        {implementation_status => 'ready'},
        {default_policy        => 'maybe'},
        {parameters            => {bad => {type => 'bogus', default => 1}}},
        {aliases               => ['a', 'a']},
        {description           => ''},
        {parameters => {style => {type => 'enum',    default => 'wrong', values => ['one']}}},
        {parameters => {count => {type => 'integer', default => -1,      min    => 0}}},
        {parameters => {flag  => {type => 'boolean', default => 'maybe'}}},
        {parameters => {bad   => {type => 'string',  default => []}}},
    ) {
        local $Markdown::Tidy::Rule::MD998::override = $override;
        eval {
            Markdown::Tidy::Rules->new(loader => TestLoader->new(['Markdown::Tidy::Rule::MD998']))
                ->catalog;
        };
        like($@, qr/Invalid|placeholder|Duplicate/, 'invalid metadata rejected');
    }
    my $mixed = Markdown::Tidy::Rules->new(
        loader => TestLoader->new(['Markdown::Tidy::Rule::MD001', 'Markdown::Tidy::Rule::MD997']))
        ->ordered;
    is_deeply([map {$_->id} @$mixed], ['MD997', 'MD001'], 'numeric priority precedes ID');
    is($mixed->[0]->implementation_status, 'ready', 'ready class with real methods accepted');
    {
        local $Markdown::Tidy::Rule::MD998::override = {id => 'MD998', aliases => []};
        my $other = Markdown::Tidy::Rule::MD998->new(prio => 1);
        is($other->prio, 1, 'priority can override default');
    }
};
done_testing;
