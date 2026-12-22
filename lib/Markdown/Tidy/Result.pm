
package Markdown::Tidy::Result;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use JSON::PP;
use Markdown::Tidy::Edits;

has $_ => (is => 'ro', required => 1)        for qw(output original);
has $_ => (is => 'ro', default  => 0)        for qw(attempts exhausted incomplete);
has $_ => (is => 'ro', default  => sub {[]}) for qw(_diagnostics _before _edits _iterations);
sub diagnostics        {[@{$_[0]->_diagnostics}]}
sub diagnostics_before {[@{$_[0]->_before}]}
sub edit_log           {[@{$_[0]->_edits}]}
sub iteration_log      {[@{$_[0]->_iterations}]}
sub changed            {$_[0]->output ne $_[0]->original ? 1 : 0}

sub has_warnings {
    scalar grep {!$_->informational && $_->policy eq 'warn'} @{$_[0]->_diagnostics};
}

sub is_valid {
    my ($self) = @_;
    return 0 if $self->incomplete;
    return (grep {!$_->informational && ($_->policy eq 'error' || $_->policy eq 'fix')}
            @{$self->_diagnostics}) ? 0 : 1;
}

sub diff {
    my ($self) = @_;
    return '' unless $self->changed;
    return Markdown::Tidy::Edits->new->diff(original => $self->original, output => $self->output);
}

sub as_hash {
    my ($self) = @_;
    my %h = map {$_ => $self->$_ ? JSON::PP::true : JSON::PP::false}
        qw(is_valid has_warnings changed exhausted incomplete);
    my $diff = $self->diff;
    return {
        %h,
        attempts => 0 + $self->attempts,
        edit_log => [map {$_->as_hash} @{$self->_edits}],
        diff     => decode('UTF-8', $diff, FB_CROAK)
    };
}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Result - result of checking or tidying Markdown

=head1 SYNOPSIS

    my $check = $mdtidy->check(source => \$markdown);
    unless ($check->is_valid) {
        my $tidy = $mdtidy->tidy(source => \$markdown);
        my $formatted = $tidy->output;
        my $remaining = $tidy->diagnostics;
        my $changes = $tidy->edit_log;
        my $diff = $tidy->diff;
        my $json_ready = $tidy->as_hash;
    }

=head1 DESCRIPTION

Both L<Markdown::Tidy> operations return this object on normal completion.
It represents one operation and keeps its source, diagnostics, and correction
outcome independent of later operations on the same formatter instance.
Callers consume the result without interpreting CLI output or exit codes.
The API does not print diagnostics or corrected source implicitly.

=head1 METHODS

=head2 is_valid

Return whether analysis completed and the checked or resulting document has no
remaining C<error> or C<fix> violations. Informational findings, warnings and disabled rules do not
make complete analysis invalid. Invalid UTF-8 makes analysis incomplete and
the result invalid, even if MD302 is C<off> or C<warn>. After C<tidy>, use final
diagnostics, not violations that have already been corrected.

=head2 has_warnings

Return whether remaining diagnostics include at least one non-informational
C<warn> violation.

=head2 incomplete

Return whether the MD302 byte gate stopped analysis before decoding, Base,
and ordinary rule checks. For invalid UTF-8, C<diagnostics> contains only the
MD302 finding if its policy is not C<off>; C<is_valid> is false even when the
array is empty. No destination is written.

=head2 output

Return resulting Markdown as UTF-8 bytes. For C<check>, return the unchanged
input snapshot; for C<tidy>, include approved corrections even when no
destination was supplied. Retrieving content does not write it. An incomplete
MD302 result returns the unchanged original raw bytes instead; these may be
invalid UTF-8 and must not be written as operation output.

=head2 diagnostics

Return an array reference of remaining diagnostics. For C<check>, these
describe the input. For C<tidy>, they describe final output, including
explanations for unavailable fixes. Lines and character columns describe the
document being diagnosed. Diagnostic objects and their JSON-ready hash
projections are separate representations; serializing diagnostics does not
make their immutable objects mutable.

=head2 diagnostics_before

Return an array reference of original-source diagnostics. For C<check>, these
have the same content as C<diagnostics>. For C<tidy>, preserve initial findings
without mixing their locations with final ones.
These are immutable pre-tidy check findings, with C<not-requested> correction
status. Do not relabel them applied/unavailable after formatting or match their
historical coordinates to later edits. The flat edit log records applied
changes; final diagnostics independently describe remaining findings, including
findings restored or introduced by corrections. An exhausted residual C<fix>
finding uses C<exhausted> unless a current unavailable-fix reason is known.
See the fixture guide for the complete diagnostic projection.

=head2 changed

Return whether C<output> differs byte-for-byte from the immutable input
snapshot. Always false for C<check> and incomplete MD302 results. It does not
indicate whether a destination was written or whether all violations were
corrected. Edits that restore the original bytes leave C<changed> false.

=head2 attempts

Return the number of correction attempts used. C<check> returns 0. C<tidy>
returns 1 through 10, or 0 when MD302 stops analysis before correction begins.
Initial correction, current-rule retries, and full-rule retries share this
budget; the post-check after attempt 10 cannot trigger attempt 11.
An unchanged traversal stops correction without exhausting the budget, even
when findings remain or edits within that traversal cancel each other.

=head2 iteration_log

Return a defensive array of booleans, one per correction attempt: true when
the traversal's final bytes differ from its starting bytes. A check or
incomplete operation returns an empty array. CLI verbose reporting uses this
history; C<as_hash> keeps its existing eight-field projection.

=head2 exhausted

Return whether C<tidy> consumed ten byte-changing attempts and still has
actionable C<fix> findings. Exhaustion is normal completion with partial corrected output, final
diagnostics, edit history, and diff. It is not an exception or incomplete
analysis. Oscillation consumes the same attempt budget without a separate
cycle detector. CLI exhaustion has status 1; fatal or incomplete processing
has status 3. See L<Markdown::Tidy::Rules>.

=head2 edit_log

Return a flat array reference of L<Markdown::Tidy::Edit> objects in application
order. Record only byte-changing edits, retaining entries even when later
edits undo them. Each entry stores the revision and half-open byte range of
the document immediately before its edit. C<check> and incomplete MD302
results return an empty array reference.
Returned arrays and JSON projections are defensive copies; changing them cannot
modify this Result or its retained history. Edit objects remain read-only.

=head2 diff

Return a deterministic original-to-C<output> unified diff as UTF-8 bytes,
formatted as specified under L</CHANGE REPORTING>. Return an empty byte string
when the two snapshots are identical, including empty documents, and for
C<check> or incomplete MD302 results.

=head2 as_hash

Return a JSON-ready hash reference with exactly these keys:

    is_valid, has_warnings, changed, attempts, exhausted, incomplete,
    edit_log, diff

The six metadata keys project their respective accessor values. C<edit_log>
is an array reference containing each Edit's C<as_hash> projection in
application order. C<diff> is the diff decoded to Unicode text for JSON,
including an empty string for incomplete MD302 results. The projection does
not duplicate C<output>, C<diagnostics>, or C<diagnostics_before>; callers
retrieve or serialize those separately.
The five boolean metadata fields are JSON booleans; C<attempts> and all Edit
offset/revision fields are JSON integers, not strings. This projection is
JSON-ready even when Perl accessor booleans use scalar 0/1 internally.

=head1 CHANGE REPORTING

The edit log identifies which rule caused each applied edit. Its flat history
uses revision-relative byte ranges; revision 0 is original input and each
byte-changing edit increments the revision by one. No-op edits and changes to
views alone add neither history entries nor revisions. See
L<Markdown::Tidy::Edits> and L<Markdown::Tidy::Edit>.

Each edit's C<reason> preserves useful user-readable context captured at the
time of application. Reliably recognized constructs can supply that context;
otherwise use the current line or block. Historical original/final coordinate
mappings and full intermediate snapshots are not required. Do not relabel
intermediate context as an original or final position.

The diff represents final textual change, not rule attribution. Generate it
from the immutable original snapshot and C<output> after editing stops.
Several rules may affect the same text, and later edits may replace or undo
earlier ones. A nonempty edit log can accompany false C<changed> and an empty
diff when corrections restore the original bytes.

=head2 Unified diff format

For differing snapshots, use headers C<--- original> and C<+++ output> without
timestamps, then standard unified hunks with three context lines on each side
where available. Use standard range notation, including zero-length ranges
for empty sides. Identical snapshots produce no headers or hunks. Ambiguous
alignments prefer the earliest source match, then the earliest output match;
identical inputs produce identical diff bytes.

Split diff source records at LF only, independently of Document's physical
line splitting. Preserve every CR as literal source content: CRLF records
retain their CR, and CR-only text can occupy one LF-delimited diff record.
Prefix records with the standard context, removal, or addition character,
without normalizing source bytes. Headers, hunk headers, and control records
end with LF. For a final source record without LF, append the display LF
needed to delimit it and follow it with the standard
C<\ No newline at end of file> marker. That delimiter belongs to the diff,
not the source. This preserves mixed EOL contents without treating CR as a
diff record separator. Empty-to-nonempty and nonempty-to-empty changes use
these conventions without inventing source lines.

On exhaustion, compare original input with returned partial output. A diff
does not imply a successful destination write. Fatal rollback returns no
Result and publishes no tentative log or final diff. An incomplete MD302
result has unchanged raw output, zero attempts, an empty log, and an empty
diff regardless of MD302 severity or whether it is C<off>.

=head1 ERRORS

A document can be invalid after a complete, normal operation. An unavailable
correction supplies an explanatory diagnostic. MD302 invalid-byte findings
instead return an incomplete Result before Base runs.

I/O, configuration, invalid-edit, Base-analysis, and internal failures C<croak>
with useful operation context and return no Result. Processing failures roll
back all tentative document changes before any destination write. Completed
output is committed by atomic file replacement or final scalar assignment,
including when source and destination are the same file or scalar. The public
API accepts no handles or streams; CLI stdout is separate.

=head1 SEE ALSO

L<Markdown::Tidy>, L<Markdown::Tidy::Edit>, L<Markdown::Tidy::Edits>,
L<Markdown::Tidy::Rules>

=cut
