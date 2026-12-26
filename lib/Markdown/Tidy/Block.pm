package Markdown::Tidy::Block;
use Moose;
use namespace::autoclean;
use Carp     qw(croak);
use Storable qw(dclone);
use Markdown::Tidy::Util::Bytes;

# All Blocks of one analysis share this reference to the immutable snapshot.
has _source => (is => 'ro', isa => 'ScalarRef[Str]', required => 1);
has $_ => (is => 'ro', isa => 'Int', required => 1) for qw(revision start_byte end_byte first_line);
has _fences         => (is => 'ro', isa => 'ArrayRef', init_arg => 'fences', default => sub {[]});
has _snapshot_facts => (is => 'ro', init_arg => '_snapshot_facts');
has bytes => (is => 'ro', isa => 'Str', lazy => 1, builder => '_build_bytes', init_arg => undef);
has _lines =>
    (is => 'ro', isa => 'ArrayRef', lazy => 1, builder => '_build_lines', init_arg => undef);

around BUILDARGS => sub {
    my ($orig, $class, @args) = @_;
    my $args = $class->$orig(@args);
    croak 'source_bytes and _source are mutually exclusive'
        if exists $args->{_source} && exists $args->{source_bytes};
    return $args if exists $args->{_source};
    my $bytes = delete $args->{source_bytes};
    croak 'source_bytes must be a defined byte string' unless defined($bytes) && !ref($bytes);
    $args->{_source} = \$bytes;
    return $args;
};

sub BUILD {
    my ($self) = @_;
    my $source = $self->_source;
    croak 'Invalid block span or revision'
        unless $self->revision >= 0
        && $self->start_byte >= 0
        && $self->start_byte < $self->end_byte
        && $self->end_byte <= length($$source);
    my $boundaries;
    if (my $facts = $self->_snapshot_facts) {
        croak 'Invalid analyzed snapshot context'
            unless ref($facts->{source_ref})
            && $facts->{source_ref} == $source
            && ref($facts->{line_at}) eq 'HASH';
        $boundaries = $facts->{line_at};
    }
    else {
        Markdown::Tidy::Util::Bytes::valid_bytes($$source);
        my ($offset, $line) = (0, 1);
        $boundaries = {0 => 1};
        for (@{Markdown::Tidy::Util::Bytes::lines($$source)}) {
            $offset += length;
            $boundaries->{$offset} = ++$line;
        }
    }
    croak 'Invalid block physical-line boundary'
        unless exists($boundaries->{$self->start_byte}) && exists($boundaries->{$self->end_byte});
    croak 'Invalid block first line' unless $self->first_line == $boundaries->{$self->start_byte};
    # Metadata supplied by Base is copied, including nested spans.
    $self->{_fences} = dclone($self->_fences);
}

sub _from_analysis {
    my ($class, %args) = @_;
    my $facts = delete $args{snapshot_facts};
    return $class->new(%args, _source => $facts->{source_ref}, _snapshot_facts => $facts);
}

sub source_bytes {${$_[0]->_source}}
sub _build_bytes {
    substr(${$_[0]->_source}, $_[0]->start_byte, $_[0]->end_byte - $_[0]->start_byte);
}
sub _build_lines {Markdown::Tidy::Util::Bytes::lines($_[0]->bytes)}
sub lines        {[@{$_[0]->_lines}]}
sub is_separator {$_[0]->bytes =~ /\A(?:\r\n|\r|\n)\z/ ? 1 : 0}
sub fences       {dclone($_[0]->_fences)}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Block - read-only view of a Markdown source span

=head1 SYNOPSIS

Construct a view of a source snapshot:

    my $block = Markdown::Tidy::Block->new(
        source_bytes => $snapshot_bytes,
        revision     => $revision,
        start_byte   => $start,
        end_byte     => $end,
        first_line   => $line_number,
    );
    my $raw_lines = $block->lines;
    my $raw_bytes = $block->bytes;

Rules normally obtain Blocks through C<< $document->blocks >>.

=head1 DESCRIPTION

A Block is a read-only view bound to a source byte snapshot, its revision, and
a zero-based half-open byte span. The same Moose class represents content
blocks and single-empty-physical-line separators. It does not own authoritative
Document state and cannot edit source bytes.

Document and Base build an ordered set covering the snapshot exactly once.
Each span starts and ends at physical-line boundaries, including document EOF,
and therefore at UTF-8 character boundaries. Content blocks are nonempty;
separator blocks cover exactly one empty physical line. An empty Document has
no Blocks, and no synthetic Block or physical line follows a final terminator.

Merging logical pieces creates a new view with one contiguous span. Empty
lines inside a fence remain exact line strings in that view. Splitting or
merging views does not edit source or change revision; it must never collapse
blank lines. Blocks do not promise recognized heading, list, or inline nodes.

=head1 ATTRIBUTES AND BUILDERS

Standalone C<new> construction validates the source and boundaries
independently; see L</BUILD>. The engine-only C<_from_analysis> constructor reuses Base's validated source and
physical-line boundaries for that snapshot.

All Blocks of one analysis share a single reference to the snapshot. Per-block
copies would make memory grow with the number of Blocks times the document
size: Perl shares a string buffer by copy-on-write at most 255 times.

C<source_bytes>, C<revision>, C<start_byte>, C<end_byte>, and C<first_line> are
read-only constructor arguments and accessors.
C<revision> is nonnegative, and the byte span lies within that immutable
snapshot. C<first_line> is the one-based physical line number at the span
start. Validate these constraints when constructing the view.

C<bytes> and C<lines> are lazy read-only attributes with named builders
C<_build_bytes> and C<_build_lines>. C<_build_bytes> slices exactly the bound
source span. C<_build_lines> splits only that span into raw physical-line byte
strings, each retaining its LF, CRLF, CR, or missing final terminator. There
are no per-line objects or records and no implicit decoding or normalization.
Concatenating C<lines> must equal C<bytes> exactly.

=head1 METHODS

=head2 BUILD

Moose calls this hook from C<new>; do not call it directly. It validates the
span, the revision and the physical-line context, and croaks if they do not fit
the source. It also copies the supplied fence metadata, so later changes by the
caller have no effect.

=head2 source_bytes

Return the whole source snapshot as a byte string, not only the span of this
Block; C<bytes> returns the span. The constructor copies its C<source_bytes>
argument, so the Block never refers to caller-owned mutable storage. The
accessor returns a copy of the snapshot.

=head2 lines

Return a new array reference of the raw physical lines in this Block, each with
its line terminator. Mutating that array or its strings cannot change cached
lines, Block bytes, or Document source.

=head2 is_separator

Return 1 if this Block is a single empty physical line, otherwise 0.
Whitespace-only lines are content. An absorbed empty line in a logical content
Block does not make that Block a separator.

=head2 fences

Return a defensive array reference of metadata entries for recognized fences
whose openers lie in this Block. The fields, including explicit or implicit closure
and safe insertion context, are defined in
L<Markdown::Tidy::Role::Base/FENCE METADATA>. Metadata spans refer to the same
snapshot and revision as this Block. This is shared boundary context, not a
new fence/container object hierarchy.

=head1 SOURCE POSITIONS

Physical-line byte offsets are derived from C<start_byte> and the exact lengths
of preceding line strings. Line numbers are derived from C<first_line> and
line order. Diagnostic character columns require decoding UTF-8 content in
that snapshot; never treat a byte offset as a character column. Subranges may
describe fence boundaries without introducing per-line records.

=head1 LIFETIME AND TRAVERSAL

Find adjacent Blocks through Document's ordered C<blocks> array. A separate
navigation class is not required. Callers may rearrange a returned defensive
array without changing Document's grouping.

After a byte-changing edit, Document constructs fresh Blocks for the new
revision before the next edit or view read. Old Blocks remain readable against
their own snapshots. They are stale for editing the current Document; an Edit
using their old revision must be rejected. The flat edit log preserves applied
edit context without requiring Blocks for every historical revision.

=head1 ERRORS

Invalid constructor spans, inconsistent source context, or unreliable
recognized boundaries are fatal operational errors and C<croak>. Missing
closing fences and unknown syntax remain analyzable. Base and Document return
no partial views and the operation discards tentative changes on fatal failure.

=head1 SEE ALSO

L<Markdown::Tidy::Document>, L<Markdown::Tidy::Role::Base>,
L<Markdown::Tidy::Edit>, L<Markdown::Tidy::Edits>

=cut
