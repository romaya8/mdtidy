package Markdown::Tidy::Document;
use Moose;
use namespace::autoclean;
use Carp     qw(croak);
use Storable qw(dclone);
use Markdown::Tidy::Edits;
with 'Markdown::Tidy::Role::Base';

has bytes => (is => 'ro', isa => 'Str', required => 1);
has original_bytes =>
    (is => 'ro', isa => 'Str', lazy => 1, default => sub {$_[0]->bytes}, init_arg => undef);
has revision        => (is => 'ro', isa      => 'Int', default => 0, init_arg => undef);
has $_              => (is => 'ro', default  => undef) for qw(source_path source_dir);
has protect_start => (is => 'ro', isa => 'Str', default => '<!-- prettier-ignore-start -->');
has protect_end => (is => 'ro', isa => 'Str', default => '<!-- prettier-ignore-end -->');
has _views          => (is => 'ro', init_arg => undef);
has _edit_log       => (is => 'ro', isa      => 'ArrayRef', default => sub {[]}, init_arg => undef);
has _fix_context    => (is => 'ro', init_arg => undef);
has _original_views => (is => 'ro', init_arg => undef);

sub BUILD {
    my ($self) = @_;
    $self->original_bytes;
    $self->{_views}          = $self->analyze(bytes => $self->bytes, revision => 0);
    $self->{_original_views} = $self->_views;
}
sub blocks         {[@{$_[0]->_views->{blocks}}]}
sub fences         {dclone($_[0]->_views->{fences})}
sub edit_log       {[@{$_[0]->_edit_log}]}

# Per-revision memo for derived data. The views hash is replaced whenever
# bytes change (_commit_edit) and restored with the original bytes
# (_rollback), so a memo stored there always matches the current bytes.
# The builder receives the internal views; it must not modify them.
sub _derived {
    my ($self, $key, $builder) = @_;
    my $views = $self->_views;
    return $views->{derived}{$key} //= $builder->($views);
}
sub protected_ranges {dclone($_[0]->_views->{protected_ranges})}
sub protection_errors {dclone($_[0]->_views->{protection_errors})}
sub is_protected_byte {
    my ($self, $offset) = @_;
    return Markdown::Tidy::Util::Span::overlaps($self->_protected_index('bytes'), $offset, $offset + 1);
}
sub is_protected_line {
    my ($self, $line) = @_;
    return 0 unless defined $line;
    return Markdown::Tidy::Util::Span::overlaps($self->_protected_index('lines'), $line, $line + 1);
}
sub is_protected_span {
    my ($self, $start, $end) = @_;
    return 0 if $start == $end;
    return Markdown::Tidy::Util::Span::overlaps($self->_protected_index('bytes'), $start, $end);
}
# Protected ranges as sorted, disjoint half-open byte or line ranges. Regions
# do not nest and are recorded in scan order.
sub _protected_index {
    my ($self, $unit) = @_;
    require Markdown::Tidy::Util::Span;
    return $self->_derived(
        "protected_$unit" => sub {
            my $ranges = $_[0]->{protected_ranges};
            return $unit eq 'bytes'
                ? [map {[$_->{start_byte}, $_->{end_byte}]} @$ranges]
                : [map {[$_->{first_line}, $_->{last_line} + 1]} @$ranges];
        }
    );
}
sub line_kind {
    my ($self, $line) = @_;
    return if $line < 1;
    return $self->_views->{line_kinds}[$line - 1];
}
sub is_literal_line {(($_[0]->line_kind($_[1]) // '') =~ /\A(?:html|code)\z/) ? 1 : 0}
sub can_edit {
    my ($self, $edit) = @_;
    return $self->can_replace($edit->start_byte, $edit->end_byte, $edit->replacement);
}
sub can_replace {
    my ($self, $start, $end, $replacement) = @_;
    my $old = $self->_views->{protected_ranges};
    for my $p (@$old) {
        return 0 if $start < $p->{end_byte} && $end > $p->{start_byte};
        if ($start == $end) {
            return 0 if $start > $p->{start_byte} && $start < $p->{end_byte};
            return 0 if $start == $p->{end_byte} && $p->{end_byte} == length($self->bytes)
                && ($p->{unterminated} || $self->bytes !~ /[\r\n]\z/);
        }
    }
    my $bytes = $self->bytes;
    substr($bytes, $start, $end - $start, $replacement);
    my $views = $self->analyze(bytes => $bytes, revision => $self->revision + 1);
    my $new = $views->{protected_ranges};
    return 0 unless @$new == @$old;
    my $delta = length($replacement) - ($end - $start);
    for my $i (0 .. $#$old) {
        my ($a, $b) = ($old->[$i], $new->[$i]);
        my $shift = $a->{start_byte} >= $end ? $delta : 0;
        return 0 unless $b->{start_byte} == $a->{start_byte} + $shift
            && $b->{end_byte} == $a->{end_byte} + $shift
            && $b->{unterminated} == $a->{unterminated};
    }
    return 1;
}
sub apply_edit     {Markdown::Tidy::Edits->new->apply(document => $_[0], edit => $_[1])}
sub is_fenced_byte {require Markdown::Tidy::Util::Span; Markdown::Tidy::Util::Span::is_fenced_byte(@_)}
sub is_fenced_line {require Markdown::Tidy::Util::Span; Markdown::Tidy::Util::Span::is_fenced_line(@_)}

sub _with_rule_context {
    my ($self, %args)    = @_;
    my ($code, $context) = (delete($args{code}), \%args);
    my $result;
    my $ok = eval {
        croak 'Rule context is not authorized for tidy/fix'
            unless ($context->{operation} // '') eq 'tidy'
            && ($context->{policy}  // '') eq 'fix'
            && ($context->{rule_id} // '') =~ /\AMD[0-9]{3}\z/
            && ref($code) eq 'CODE'
            && !$self->_fix_context;
        $self->{_fix_context} = {%$context};
        $result = $code->();
        1;
    };
    $self->{_fix_context} = undef;
    unless ($ok) {my $error = $@; $self->_rollback; croak $error}
    return $result;
}

sub _commit_edit {
    my ($self, $bytes, $edit) = @_;
    my $revision = $self->revision + 1;
    my $views    = $self->analyze(bytes => $bytes, revision => $revision);
    $self->{bytes}    = $bytes;
    $self->{revision} = $revision;
    $self->{_views}   = $views;
    push @{$self->_edit_log}, $edit;
}

sub _rollback {
    my ($self) = @_;
    $self->{bytes}     = $self->original_bytes;
    $self->{revision}  = 0;
    $self->{_edit_log} = [];
    $self->{_views}    = $self->_original_views;
}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Document - source-preserving Markdown document

=head1 SYNOPSIS

Interface after the MD302 byte-validation gate:

    my $doc = Markdown::Tidy::Document->new(
        bytes       => $valid_utf8_bytes,
        source_path => $absolute_path_or_undef,
        source_dir  => $directory_or_undef,
    );
    my $blocks = $doc->blocks;
    my $changed = $doc->apply_edit($edit);

The engine establishes the active rule's authorized fix context before calling
C<apply_edit>; constructing an Edit alone does not authorize a correction.

=head1 DESCRIPTION

Document owns the authoritative current UTF-8 bytes, immutable original bytes,
current revision, and flat applied-edit history for one operation. Revision 0
is the original input. Each byte-changing individual edit advances the revision
by one. Grouping source into blocks does not change bytes or revision.

L<Markdown::Tidy::Role::Base> supplies lossless block grouping and reliable
fence/container boundaries. Rules recognize other syntax needed for their
checks and may share helpers. Syntax recognized by neither Base nor a rule
remains text. No whole-document AST or parser dependency is specified.

=head1 CONSTRUCTION AND SOURCE CONTEXT

C<< new(bytes => $bytes, source_path => $path, source_dir => $dir) >> receives a
scalar byte string already validated by MD302. It takes its own snapshot;
changing the caller's scalar later cannot change the Document. Decoded Perl
character strings are encoded once by the operation entry point, before MD302.
Invalid byte input produces an incomplete MD302 Result before Document exists.

The public operation accepts file and scalar sources, not filehandles or I/O
objects. File input is read as raw bytes. CLI stdin supplies scalar bytes with
unknown source context. Document itself neither reads nor writes files.

For a file source, C<source_path> is the absolute, lexically normalized local
pathname and C<source_dir> is its directory. Resolve relative paths at operation
entry without dereferencing the source symlink. For an anonymous scalar or
stdin, both values are C<undef>. Never infer a directory from the working
directory or an output pathname. These accessors remain stable across edits.

MD303 skips local-target checking when C<source_dir> is unknown. MD304's
C<skill> schema still checks independent metadata constraints and reports the
unavailable directory-name comparison. MD305 can check fragment-only links
without a directory; cross-file checks require it. An explicit link to the
normalized C<source_path> uses current in-memory bytes. Other Markdown targets
are operation-local read-only snapshots, never recursively tidied.

=head1 METHODS

=head2 BUILD

Moose calls this hook from C<new>; do not call it directly. It keeps the
original bytes and runs the initial Base analysis, so C<new> croaks if the bytes
are not valid UTF-8.

=head2 bytes, original_bytes, revision

Return current bytes, immutable input bytes, and the current integer revision.
Byte strings retain LF, CRLF, CR, and missing final terminators exactly. Source
loading and view construction never normalize line endings or whitespace;
MD009 and MD047 own the applicable corrections.

=head2 source_path, source_dir

Return the stable source context described under
L</CONSTRUCTION AND SOURCE CONTEXT>.

=head2 blocks

Blocks retain actual source bytes, including protected payloads; scanners skip
protected spans rather than treating a Block as a parsed Markdown node.

Return a defensive array reference of read-only L<Markdown::Tidy::Block>
objects in source order. Content blocks and one-empty-physical-line separator
blocks use the same class. They cover current bytes exactly once; concatenating
their C<bytes> reproduces C<bytes> on Document. An empty Document returns C<[]>.
Repeated, leading, and trailing empty lines remain distinct separators unless
absorbed into a recognized logical block, where their bytes remain intact.

Each Block binds its source snapshot, revision, and half-open byte span. After
a byte-changing edit, return fresh Blocks for the new revision. An old Block
remains readable as a view of its old snapshot; its offsets cannot edit the
current Document. Rules find neighbours through this ordered array; no
navigation class is required.

Base may split or merge view blocks to expose rule-relevant subranges without
editing bytes. Such a grouping change retains revision and spans and may
replace the Block array.

=head2 fences

Return defensive fence metadata for the current revision, using the field
contract in L<Markdown::Tidy::Role::Base/FENCE METADATA>. These context facts
are not blanket exemptions: each rule decides which ranges it inspects.

=head2 is_fenced_byte($byte_offset)

Return true if the byte offset falls inside any code fence block.

=head2 is_fenced_line($line_number)

Return true if the physical line falls inside any code fence block.

=head2 protect_start, protect_end

Read the literal marker strings used by Base. The engine supplies effective
Config values; direct Document construction defaults to the Prettier spellings
in L<Markdown::Tidy/PROTECTED REGIONS>.

=head2 protected_ranges, protection_errors

Return defensive copies of current-revision protection metadata. Ranges have
half-open C<start_byte>/C<end_byte>, inclusive C<first_line>/C<last_line> and
C<unterminated>. They include markers and terminators; a stray end is a
one-line range. Errors contain C<kind> (C<stray-end>, C<nested-start> or
C<unterminated>) and one-based C<line>. MD308 owns their diagnostic wording.

=head2 is_protected_byte($offset), is_protected_line($line)

Query whether a byte or physical line belongs to a protected range. The
queries return 1 or 0 and binary-search the current revision's ranges, so
asking for every line stays cheap.

=head2 is_protected_span($start, $end)

Return 1 if a nonempty half-open byte span overlaps protected bytes, otherwise
0.

=head2 line_kind($line)

Return what a physical line is inside its lists and blockquotes, or C<undef>
for a line that does not exist:

=over 4

=item C<paragraph>, C<continuation>

The first or a further line of a paragraph. Tables and link reference
definitions count as paragraphs.

=item C<heading>, C<underline>

An ATX heading, or the underline of a Setext heading. The text of a Setext
heading has the kind C<paragraph> or C<continuation>.

=item C<html>, C<code>

A line of an HTML block or of indented code.

=item C<break>, C<blank>, C<fence>, C<protected>

A thematic break, a blank line or an empty list item, a line of a fenced code
block including its fences, or a line of a protected region.

=back

Lines of front matter have a kind too, but it means nothing.

=head2 is_literal_line($line)

Return 1 for a line of an HTML block or of indented code, otherwise 0. Its text
is not Markdown, so a rule must not report or change Markdown syntax in it.

=head2 can_edit($edit), can_replace($start, $end, $replacement)

Test preservation before proposing a correction. Reject overlap with protected
bytes, insertions inside protection and changes that alter marker recognition.
Outside insertions must retain each marker as its own physical line. An
unmatched region protects EOF; a protected final line without a terminator
cannot acquire one. Analysis of candidate bytes does not mutate the document.
The central edit validator repeats this check and rolls back on violations;
fixers must skip forbidden edits before updating their offset bookkeeping.

=head2 _derived($key, $builder)

Internal per-revision memo for utilities such as
L<Markdown::Tidy::Util::Span>. Return the value cached under C<$key> for the
current revision, calling C<< $builder->($views) >> once to compute it. The
builder receives the internal, uncopied views (C<fences>, C<protected_ranges>)
and must neither modify them nor return data that callers may change. A
byte-changing edit or a rollback switches to another revision's memo.

=head2 edit_log

Return a defensive array reference containing the flat sequence of applied,
byte-changing L<Markdown::Tidy::Edit> objects in application order. No-op edits
are absent. Each entry addresses its own before-revision; later changes do
not rewrite its identity or attribution. See L<Markdown::Tidy::Edits> and
L<Markdown::Tidy::Result/CHANGE REPORTING> for reporting.

=head2 apply_edit($edit)

Validate that the argument satisfies the L<Markdown::Tidy::Edit> contract,
matches the active authorized C<tidy>/C<fix> rule and its canonical C<rule_id>,
and addresses the current revision. Validate byte bounds, UTF-8 boundaries,
and replacement bytes before delegating one edit to the central
L<Markdown::Tidy::Edits> component. Stale or unauthorized edits are fatal
operational errors, even when their replacement would be a no-op.

Return a boolean indicating whether bytes changed. An equal replacement
returns false without advancing revision or entering the history. For a
change, update current bytes, increment revision, append the edit, and refresh
Base and all revision-dependent views synchronously. The next edit and the
next view read must observe this refreshed state. Do not accept a batch of
ranges against one before-revision; subsequent edits address the new revision.

A fatal edit or analysis failure aborts the whole operation: restore original
bytes, revision 0, and an empty edit history, then C<croak> with the cause and
available location. No partial Result or applied-change report is returned.
All corrections remain in memory; no Document method writes source files.

=head1 SOURCE POSITIONS AND HISTORY

The engine-only C<_with_rule_context> helper receives C<rule_id>, C<operation>,
C<policy> and a C<code> callback. It scopes edit authorization to an active
C<tidy>/C<fix> invocation and clears it on return or failure. A callback failure
rolls the whole document back and throws. These underscore methods are internal
engine interfaces, not authorization grants for public formatter callers.

C<_commit_edit($bytes, $edit)> refreshes analysis before publishing changed
bytes, revision and history. C<_rollback> restores the original snapshot and
views without rerunning a scanner that may have just failed.

Edit and view spans are zero-based half-open byte ranges in their named
revision. Span boundaries must fall at UTF-8 character boundaries; do not
add character counts to byte offsets. Diagnostic lines and character columns
are one-based and belong to the diagnostic's own source snapshot. Columns
count Unicode characters, not bytes or display cells. LF, CRLF, and CR are
terminators, not column characters; the position after a line's content is
its character length plus one.

No synthetic physical line follows a final terminator. Empty input has no
physical line 1; report EOF as an explicit boundary when needed. Excluding
front matter from ordinary semantic checks must not renumber physical lines
or hide its raw ranges and key/value positions from MD304. Heading IDs and
other rule-specific decoded views are refreshed after edits.
An EOF diagnostic without a physical line projects C<line> and C<column> as
C<null>, with C<byte_offset> equal to this snapshot's byte length. Empty input
therefore uses offset 0. The rule ID distinguishes decoded-document boundaries
from MD302 invalid-byte findings; the fixture guide defines ordering.

Capture readable source context when an edit is applied. The original bytes,
current bytes, flat edit log, and per-edit context suffice for change reporting;
full intermediate snapshots and original/final historical line mappings are
not required. Never present an intermediate diagnostic coordinate as an
original or final location. The original-to-final diff describes the final
textual change; the log identifies the responsible rules.

=head1 MALFORMED INPUT AND ERRORS

Unknown syntax stays text unless a rule recognizes it. An unclosed fence has
an implicit CommonMark boundary and is available to MD301, not a fatal error.
If Base cannot determine a recognized boundary or source span reliably,
C<croak> rather than returning partial views. Unavailable corrections instead
produce rule diagnostics. MD302 invalid bytes remain the separate incomplete
Result outcome described in L<Markdown::Tidy::Rule::MD302>.

There is no configured input-size or nesting limit. Processing requires memory
for the whole source and its views; never analyze a truncated prefix. An
operating-system out-of-memory kill may not be catchable. Complete analysis
and correction in memory before any operation-level output is attempted.

=head1 SEE ALSO

L<Markdown::Tidy>, L<Markdown::Tidy::Block>, L<Markdown::Tidy::Role::Base>,
L<Markdown::Tidy::Edit>, L<Markdown::Tidy::Edits>, L<Markdown::Tidy::Result>

=cut
