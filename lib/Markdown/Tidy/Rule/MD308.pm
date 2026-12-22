package Markdown::Tidy::Rule::MD308;
use Moose;
use namespace::autoclean;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {id => 'MD308', description => 'Malformed protection markers',
        implementation_status => 'ready', default_policy => 'error',
        aliases => [], tags => ['project-specific'], parameters => {}};
}
sub check {
    my ($self, %args) = @_;
    my %messages = (
        'stray-end' => 'Protection end marker has no matching start.',
        'nested-start' => 'Nested protection start marker.',
        'unterminated' => 'Protection start marker has no matching end.',
    );
    return [map {{rule => 'MD308', policy => $self->default_policy,
        line => $_->{line}, column => 1, message => $messages{$_->{kind}},
        correction => {status => 'not-requested', message => undef}}}
        @{$args{document}->protection_errors}];
}
sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    $_->{correction} = {status => 'unavailable',
        message => 'Repair protection markers manually; protected bytes are preserved.'}
        for @$diagnostics;
    return {diagnostics => $diagnostics, action => 'continue'};
}
__PACKAGE__->meta->make_immutable;
1;

=head1 NAME

Markdown::Tidy::Rule::MD308 - malformed protection markers

=head1 DESCRIPTION

Report stray end markers, nested starts and unmatched outer starts. Default
policy is C<error>; automatic correction is unavailable. Nested starts increase
the depth: protection ends only at the matching outer end or EOF. A stray end
protects its own physical line. Disabling MD308 suppresses findings without
disabling byte protection. See L<Markdown::Tidy/PROTECTED REGIONS>.

=head1 METHODS

=head2 metadata

Return the rule identity, default policy and empty parameter schema.

=head2 check(document => $document, params => $params)

Return structural marker findings from the current document analysis.

=head2 tidy(document => $document, params => $params)

Return findings with unavailable correction explanations; never edit markers.

=cut
