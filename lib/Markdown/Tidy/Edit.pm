package Markdown::Tidy::Edit;
use Moose;
use namespace::autoclean;
use Carp   qw(croak);
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;

has $_ => (is => 'ro', isa => 'Str', required => 1) for qw(rule_id replacement reason);
has $_ => (is => 'ro', isa => 'Int', required => 1) for qw(revision start_byte end_byte);

sub BUILD {
    my ($self) = @_;
    croak 'Invalid edit rule ID' unless $self->rule_id =~ /\AMD[0-9]{3}\z/;
    croak 'Invalid edit revision or range'
        unless $self->revision >= 0
        && $self->start_byte >= 0
        && $self->end_byte >= $self->start_byte;
    Markdown::Tidy::Util::Bytes::valid_bytes($self->replacement);
    croak 'Empty edit reason' unless length $self->reason;
}

sub as_hash {
    my ($self) = @_;
    my $replacement = $self->replacement;
    return {
        rule_id     => $self->rule_id,
        revision    => 0 + $self->revision,
        start_byte  => 0 + $self->start_byte,
        end_byte    => 0 + $self->end_byte,
        replacement => decode('UTF-8', $replacement, FB_CROAK),
        reason      => $self->reason
    };
}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Edit - immutable description of one source edit

=head1 SYNOPSIS

Create and apply a rule edit:

    my $edit = Markdown::Tidy::Edit->new(
        rule_id     => $rule_id,
        revision    => $doc->revision,
        start_byte  => $start_byte,
        end_byte    => $end_byte,
        replacement => $replacement_bytes,
        reason      => $explanation,
    );
    my $changed = $doc->apply_edit($edit);

=head1 DESCRIPTION

An Edit is a read-only Moose object with six fields. It describes one
replacement against the document revision immediately before application.
Rules submit it through C<Document-E<gt>apply_edit($edit)>; construction alone
does not authorize or apply an edit. Central validation and application belong
to L<Markdown::Tidy::Edits>.

=head1 FIELDS

=head2 rule_id

Canonical ID of the rule requesting the change. Application requires that it
match the active rule authorized to fix the document.

=head2 revision

Nonnegative document revision to which the byte range refers. Original input
has revision 0; each byte-changing edit increments it by one. An Edit against
a stale revision is invalid, even if its numeric offsets still fit.

=head2 start_byte

Zero-based start byte offset in the before-edit document. It must be a UTF-8
code-point boundary and no greater than C<end_byte>.

=head2 end_byte

Exclusive end byte offset in the same before-edit document. It must be a UTF-8
code-point boundary and no greater than the document's byte length. Equal
start and end offsets describe an insertion, including insertion at EOF.

=head2 replacement

Valid UTF-8 bytes replacing C<[start_byte, end_byte)>. An empty byte string
describes deletion. Byte offsets must not be calculated from character counts.
Replacing a range with identical bytes is a no-op: it returns false and creates
no history entry or revision increment.

=head2 reason

User-readable explanation of the change, stored as Unicode text. Capture
useful location context when creating the edit: use a reliably recognized
heading or other construct when available, otherwise the current line or
block. Such context refers to the before-edit revision; it is not an original
or final location mapping. Historical coordinate maps and intermediate
snapshots are not required.

=head1 METHODS

=head2 BUILD

Moose calls this hook from C<new>; do not call it directly. It validates the
canonical ID, nonnegative revision and range, UTF-8 replacement bytes and
nonempty reason, and croaks if one is invalid. Bounds against a document are
validated later during application.

=head2 as_hash

Return a JSON-ready hash reference with exactly the six keys C<rule_id>,
C<revision>, C<start_byte>, C<end_byte>, C<replacement>, and C<reason>.
Decode C<replacement> from UTF-8 bytes to Unicode text for JSON. Preserve the
before-edit byte offsets as integers; decoding replacement text does not
convert those coordinates to character offsets. Serializing an Edit does
not change its read-only fields.

=head1 HISTORY

C<Result-E<gt>edit_log> retains byte-changing Edit objects in a flat array
reference in application order, including changes later undone. Subsequent
edits use the current document and revision; same-region replacements and
same-offset insertions are valid in that sequential model. No edit batches
or overlap conflict resolver are provided.

=head1 SEE ALSO

L<Markdown::Tidy::Document>, L<Markdown::Tidy::Edits>,
L<Markdown::Tidy::Result>

=cut
