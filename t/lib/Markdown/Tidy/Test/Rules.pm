package Markdown::Tidy::Test::Rule;
use Moose;
extends 'Markdown::Tidy::Rule';
has rule_id => (is => 'ro', required => 1);
has on_check => (
    is      => 'ro',
    default => sub {
        sub {[]}
    }
);
has on_tidy => (
    is      => 'ro',
    default => sub {
        sub {+{diagnostics => []}}
    }
);

sub metadata {
    +{  id                    => $_[0]->rule_id,
        description           => 'Synthetic engine test rule',
        implementation_status => 'ready',
        default_policy        => 'off',
        aliases               => [],
        tags                  => [],
        parameters            => {}
    };
}
sub check {my $self = shift; $self->on_check->($self, @_)}
sub tidy  {my $self = shift; $self->on_tidy->($self, @_)}

package Markdown::Tidy::Test::Rules;
use Moose;
extends 'Markdown::Tidy::Rules';
use Markdown::Tidy::Rule::MD302;
has test_rules => (is => 'ro', default => sub {[]});

sub _build_catalog {
    +{  MD302 => Markdown::Tidy::Rule::MD302->new,
        map {$_->id => $_} @{$_[0]->test_rules}
    };
}
1;

=head1 NAME

Markdown::Tidy::Test::Rules - synthetic catalog for engine contract tests

=head1 DESCRIPTION

The test registry combines the real MD302 byte gate with isolated ready rule
callbacks. C<test_rules> supplies the ordinary rules. Each synthetic rule's
C<rule_id>, C<on_check> and C<on_tidy> define its metadata and behavior; inherited
C<prio> controls scheduling. No test callback replaces Document or Edit logic.

=cut
