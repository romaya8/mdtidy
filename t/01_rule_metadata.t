use strict;
use warnings;
use Test::More;
use File::Find;

my @files;
find(sub {push @files, $File::Find::name if /\AMD[0-9]{3}\.pm\z/}, 'lib/Markdown/Tidy/Rule');
is(scalar @files, 47, 'all rule modules present');

sub verify_metadata {
    my ($rule, $id) = @_;
    is($rule->id, $id, 'canonical identity');
    like($rule->implementation_status,
        qr/\A(?:pending|ready)\z/, 'explicit behavioral availability');
    is($rule->prio, 100, 'default priority');
    like($rule->default_policy, qr/\A(?:off|warn|error|fix)\z/, 'policy schema');
    ok(length $rule->description, 'description');
    is(ref $rule->parameter_schema, 'HASH', 'parameter schema');
    for my $method (qw(check tidy)) {
        if ($rule->implementation_status eq 'pending') {
            eval {$rule->$method(document => undef, params => {})};
            like($@, qr/pending/, "$method throws rather than claiming success");
        }
        else {
            isnt(
                $rule->can($method),
                Markdown::Tidy::Rule->can($method),
                "$method has a concrete implementation"
            );
        }
    }
    my $schema = $rule->parameter_schema;
    $schema->{forged} = {};
    ok(!exists $rule->parameter_schema->{forged}, 'defensive schema');
}
for my $file (sort @files) {
    (my $class = $file) =~ s{^lib/|\.pm$}{}g;
    $class =~ s{/}{::}g;
    subtest $class => sub {
        my $loaded = eval {require $file =~ s{^lib/}{}r; 1};
        ok($loaded,            'scaffold loads successfully') or return;
        ok($class->can('new'), 'loadable metadata class')     or return;
        my $rule = $class->new;
        my ($id) = $class =~ /(MD[0-9]{3})$/;
        verify_metadata($rule, $id);
    };
}
{

    package Markdown::Tidy::Test::Ready;
    use Moose;
    extends 'Markdown::Tidy::Rule';

    sub metadata {
        +{  id                    => 'MD998',
            implementation_status => 'ready',
            description           => 'Ready metadata',
            default_policy        => 'error',
            parameters            => {},
            aliases               => [],
            tags                  => []
        };
    }
    sub check {die 'ready behavior must not run in a metadata test'}
    sub tidy  {die 'ready behavior must not run in a metadata test'}
}
subtest 'ready rule metadata does not invoke behavior' => sub {
    verify_metadata(Markdown::Tidy::Test::Ready->new, 'MD998');
};
done_testing;
