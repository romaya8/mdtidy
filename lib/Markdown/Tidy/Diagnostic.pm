package Markdown::Tidy::Diagnostic;
use Moose;
use namespace::autoclean;
use Storable qw(dclone);
use JSON::PP ();

has $_            => (is => 'ro', required  => 1) for qw(rule policy message line column);
has byte_offset   => (is => 'ro', predicate => 'has_byte_offset');
has informational => (is => 'ro', isa       => 'Bool',       default  => 0);
has _correction   => (is => 'ro', init_arg  => 'correction', required => 1);
sub correction {dclone($_[0]->_correction)}

sub as_hash {
    my ($self) = @_;
    return {
        map({$_ => $self->$_} qw(rule policy message)),
        map({$_ => defined($self->$_) ? 0 + $self->$_ : undef} qw(line column)),
        $self->has_byte_offset ? (byte_offset => 0 + $self->byte_offset) : (),
        correction => $self->correction,
        $self->informational ? (informational => JSON::PP::true) : ()
    };
}
__PACKAGE__->meta->make_immutable;
1;

=head1 NAME

Markdown::Tidy::Diagnostic - immutable finding on one source snapshot

=head1 METHODS

=head2 rule, policy, message, line, column, byte_offset, has_byte_offset

Read-only finding fields. Byte offsets identify undecodable input or EOF;
line and column are undefined for these locations.

=head2 informational

Return whether the finding explains a retained construct without requesting
correction. Informational findings preserve the configured policy but do not
affect validity, warnings, or correction retries. The JSON projection adds
C<informational: true> only for these findings; otherwise omit the field.

=head2 correction, as_hash

Return defensive correction data or the complete JSON-ready projection.
Diagnostic fields follow the fixture guide. Findings belong to one snapshot;
later correction does not relabel original findings.

=cut
