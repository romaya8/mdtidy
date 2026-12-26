package Markdown::Tidy::Edits;
use Moose;
use namespace::autoclean;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;

sub apply {
    my ($self, %args) = @_;
    my ($doc,  $edit) = @args{qw(document edit)};
    croak 'Expected Document' unless blessed($doc) && $doc->isa('Markdown::Tidy::Document');
    my $changed;
    my $ok = eval {
        croak 'Expected Edit' unless blessed($edit) && $edit->isa('Markdown::Tidy::Edit');
        my $context = $doc->_fix_context;
        croak 'Edit is not authorized for active tidy/fix rule'
            unless $context
            && $context->{operation} eq 'tidy'
            && $context->{policy} eq 'fix'
            && $context->{rule_id} eq $edit->rule_id;
        croak 'Stale edit revision for '
            . $edit->rule_id
            . ': expected '
            . $doc->revision
            . ', received '
            . $edit->revision . '.'
            unless $edit->revision == $doc->revision;
        my $bytes = $doc->bytes;
        croak 'Invalid edit range bounds for ' . $edit->rule_id
            unless $edit->start_byte >= 0
            && $edit->end_byte >= $edit->start_byte
            && $edit->end_byte <= length($bytes);
        croak 'Invalid UTF-8 edit boundary for ' . $edit->rule_id
            unless Markdown::Tidy::Util::Bytes::boundary($bytes, $edit->start_byte)
            && Markdown::Tidy::Util::Bytes::boundary($bytes, $edit->end_byte);
        Markdown::Tidy::Util::Bytes::valid_bytes($edit->replacement);
        croak 'Edit would change protected source or marker boundaries'
            unless $doc->can_edit($edit);
        my $length = $edit->end_byte - $edit->start_byte;
        $changed = substr($bytes, $edit->start_byte, $length) ne $edit->replacement;

        if ($changed) {
            substr($bytes, $edit->start_byte, $length, $edit->replacement);
            $doc->_commit_edit($bytes, $edit);
        }
        1;
    };
    unless ($ok) {my $error = $@; $doc->_rollback; croak $error}
    return $changed ? 1 : 0;
}

sub diff {
    my ($self,     %args)   = @_;
    my ($original, $output) = @args{qw(original output)};
    Markdown::Tidy::Util::Bytes::valid_bytes($_) for ($original, $output);
    return '' if $original eq $output;
    my @a = $original =~ /[^\n]*\n|[^\n]+\z/g;
    my @b = $output   =~ /[^\n]*\n|[^\n]+\z/g;
    my ($n, $m) = (scalar @a, scalar @b);
    my @matches;
    _matches(\@a, \@b, 0, $n, 0, $m, \@matches);
    my (@ops, $i, $j);
    ($i, $j) = (0, 0);

    for my $match (@matches) {
        my ($ai, $bj) = @$match;
        push @ops, ['-', $a[$i++]] while $i < $ai;
        push @ops, ['+', $b[$j++]] while $j < $bj;
        push @ops, [' ', $a[$i++]];
        ++$j;
    }
    push @ops, ['-', $a[$i++]] while $i < $n;
    push @ops, ['+', $b[$j++]] while $j < $m;
    my (@groups, @old, @new);
    my ($oc, $nc) = (0, 0);
    for my $k (0 .. $#ops) {
        $old[$k] = $oc;
        $new[$k] = $nc;
        ++$oc unless $ops[$k][0] eq '+';
        ++$nc unless $ops[$k][0] eq '-';
        next if $ops[$k][0] eq ' ';
        my ($start, $end) = ($k > 3 ? $k - 3 : 0, $k + 3 < $#ops ? $k + 3 : $#ops);
        if (@groups && $start <= $groups[-1][1] + 1) {$groups[-1][1] = $end}
        else                                         {push @groups, [$start, $end]}
    }
    my $diff = "--- original\n+++ output\n";
    for my $group (@groups) {
        my ($start, $end) = @$group;
        my ($ac,    $bc)  = (0, 0);
        for my $k ($start .. $end) {
            ++$ac unless $ops[$k][0] eq '+';
            ++$bc
                unless $ops[$k][0] eq '-';
        }
        my $ar = _range($old[$start], $ac);
        my $br = _range($new[$start], $bc);
        $diff .= "@@ -$ar +$br @@\n";
        for my $k ($start .. $end) {
            my ($kind, $line) = @{$ops[$k]};
            $diff .= $kind . $line;
            $diff .= "\n\\ No newline at end of file\n" unless $line =~ /\n\z/;
        }
    }
    return $diff;
}

sub _matches {
    my ($a, $b, $alo, $ahi, $blo, $bhi, $matches) = @_;
    # Equal leading records are always the earliest possible optimal match.
    # Do not similarly trim a suffix: repeated records can match earlier.
    while ($alo < $ahi && $blo < $bhi && $a->[$alo] eq $b->[$blo]) {
        push @$matches, [$alo++, $blo++];
    }
    return if $alo == $ahi || $blo == $bhi;
    if ($ahi - $alo == 1) {
        for my $j ($blo .. $bhi - 1) {
            if ($a->[$alo] eq $b->[$j]) {
                push @$matches, [$alo, $j];
                last;
            }
        }
        return;
    }
    my $mid   = int(($alo + $ahi) / 2);
    my $split = _middle_match($a, $b, $alo, $ahi, $blo, $bhi, $mid);
    # The rolling rows are released before descending. Each level halves the
    # source interval and partitions the output: O(n*m) time, O(n+m) space.
    _matches($a, $b, $alo, $mid, $blo,   $split, $matches);
    _matches($a, $b, $mid, $ahi, $split, $bhi,   $matches);
}

sub _middle_match {
    my ($a, $b, $alo, $ahi, $blo, $bhi, $mid) = @_;
    my $width   = $bhi - $blo;
    my @length  = (0) x ($width + 1);
    my @first_a = ($ahi) x ($width + 1);
    my @first_b = ($bhi) x ($width + 1);
    my @cross   = ($bhi) x ($width + 1);
    for (my $i = $ahi - 1; $i >= $alo; --$i) {
        my (@next_length, @next_a, @next_b, @next_cross);
        ($next_length[$width], $next_a[$width], $next_b[$width], $next_cross[$width]) =
            (0, $ahi, $bhi, $bhi);
        for (my $j = $width - 1; $j >= 0; --$j) {
            if ($a->[$i] eq $b->[$blo + $j]) {
                $next_length[$j] = 1 + $length[$j + 1];
                $next_a[$j]      = $i;
                $next_b[$j]      = $blo + $j;
                $next_cross[$j]  = $i >= $mid ? $blo + $j : $cross[$j + 1];
            }
            elsif (
                $length[$j] > $next_length[$j + 1]
                || ($length[$j] == $next_length[$j + 1]
                    && ($first_a[$j] < $next_a[$j + 1]
                        || (   $first_a[$j] == $next_a[$j + 1]
                            && $first_b[$j] <= $next_b[$j + 1])
                    )
                )
            ) {
                ($next_length[$j], $next_a[$j], $next_b[$j], $next_cross[$j]) =
                    ($length[$j], $first_a[$j], $first_b[$j], $cross[$j]);
            }
            else {
                ($next_length[$j], $next_a[$j], $next_b[$j], $next_cross[$j]) =
                    ($next_length[$j + 1], $next_a[$j + 1], $next_b[$j + 1], $next_cross[$j + 1]);
            }
        }
        @length  = @next_length;
        @first_a = @next_a;
        @first_b = @next_b;
        @cross   = @next_cross;
    }
    # Length ties compare the first matching pair. Equal first pairs lead to
    # the same canonical suffix, so these coordinates decide the whole tie.
    # Carry the first match at/after the source midpoint through those choices;
    # it partitions the canonical subsequence without a dense traceback table.
    return $cross[0];
}

sub _range {
    my ($before, $count) = @_;
    my $start = $count ? $before + 1 : $before;
    return $count == 1 ? "$start" : "$start,$count";
}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Edits - validation and application of individual edits

=head1 SYNOPSIS

Central interface, called by C<Document-E<gt>apply_edit($edit)>:

    my $changed = $engine->apply(document => $doc, edit => $edit);

Each call accepts one L<Markdown::Tidy::Edit> and returns a boolean indicating
whether document bytes changed.

=head1 DESCRIPTION

Rules submit edits through C<Document-E<gt>apply_edit($edit)>. That controlled
entry point delegates validation and application to this component. Apply
one edit at a time against the current document; there are no edit batches or
overlap conflict resolver. A rule updates its document and obtains current
positions as it proceeds.

=head1 METHODS

=head2 apply(document => $doc, edit => $edit)

Validate one L<Markdown::Tidy::Edit> and apply it to the
L<Markdown::Tidy::Document>. Return 1 if the document bytes changed and 0 if the
replacement equals the current bytes.

An invalid edit rolls the document back to its original bytes, which discards
all edits applied before it, and then croaks. See
L</VALIDATION AND APPLICATION> for the checks.

=head2 diff(original => $bytes, output => $bytes)

Return a unified diff of two UTF-8 byte strings as bytes, or an empty string if
they are equal. It croaks if one of them is not valid UTF-8. The same input
always gives the same diff; L<Markdown::Tidy::Result/Unified diff format>
defines the format.

=head1 VALIDATION AND APPLICATION

The internal C<_range($before, $count)> formats a standard hunk range.

Alignment uses linear retained memory in the input/output record counts;
worst-case CPU work remains quadratic. C<_matches> reconstructs the canonical
matching subsequence by dividing source intervals. C<_middle_match> uses rolling
LCS rows with first-match coordinates to preserve the earliest-source, then
earliest-output tie break when choosing each division. Hunk rendering retains
the same record and context rules independently of alignment.

Authorize an edit only during an active C<tidy> operation, for the active rule
whose configured policy is C<fix>. The edit's C<rule_id> must identify
that rule and its C<revision> must equal the current document revision.

Require C<0 E<lt>= start_byte E<lt>= end_byte E<lt>= source byte length>.
Both endpoints must be UTF-8 code-point boundaries, and C<replacement> must
contain valid UTF-8 bytes. An insertion has an empty half-open range; a
deletion has empty replacement bytes. Invalid edits abort the operation; they
are not unavailable-fix diagnostics.

Reject edits touching protected bytes or altering recognized marker boundaries
through L<Markdown::Tidy::Document/can_edit>. Rules test eligibility before
submitting an edit; a missed protection check is an operational error with
complete rollback, never a partially modified protected region.

After validation, compare the selected bytes with the replacement. A no-op
returns false without a history entry or revision increment. A byte-changing
edit replaces the range, records the Edit, increments the revision by one,
and returns true. Refresh revision-specific document views and shared Base
analysis before another edit or view is used. Merely splitting views or
reanalyzing Base does not increment the revision.

Sequential replacements of the same region and insertions at the same current
offset are valid when each addresses the current revision. A cached range
from an earlier revision is rejected, even if its numeric offsets still fit.
Rule priority orders rule execution; it does not arbitrate edits.

=head1 CHANGE TRACKING

The immutable original snapshot has revision 0. Each byte-changing edit
advances the revision by exactly one, across all rule passes and retries.
Record applied Edit objects in one flat array reference in application order.
Each object's range and revision identify the document immediately before
that edit. Rebuilding views never resets this identity.

Retain every applied edit, including edits later replaced or undone. History
can therefore be nonempty while original and final bytes are identical. The
Result's C<changed> accessor compares those two snapshots; it does not test
whether history is nonempty.

Store useful user-readable location context in C<reason> when creating the
edit. Use a reliably recognized heading or other construct when available;
otherwise describe the current line or block. Do not present such context as
an original or final location. Historical coordinate mappings, classifications
of superseded edits, and full intermediate snapshots are not required.

The original-to-output diff describes final textual changes, not rule
attribution. See L<Markdown::Tidy::Result/CHANGE REPORTING>.

=head1 CONVERGENCE

Only the scheduler controls rule retries; applying an edit does not invoke
rules recursively. Initial correction, current-rule retries, and full-rule
retries share a budget of ten correction attempts. Post-check after the tenth
attempt does not authorize an eleventh. There is no separate cycle detector:
oscillating corrections consume the same budget.

Exhaustion returns a normal invalid Result with partial output, its edit log,
and its original-to-output diff. Unchanged bytes do not imply validity.
The scheduler contract is specified in L<Markdown::Tidy::Rules>.

=head1 UNAVAILABLE FIXES

When no justified edit exists, preserve the affected source and report the
violation, its explanation, and why automated fixing is not possible.
Do not guess code languages, invent headings, remove arbitrary HTML, or
rewrite prose to make a check disappear.

=head1 OUTPUT AND ERRORS

All tentative edits stay in memory until processing completes. This component
does not write destinations or print output. I/O, configuration, invalid-edit,
Base-analysis, and internal failures C<croak> with useful operation context.
Roll back the entire document, discard tentative edit history, return no
Result, and perform no destination write after such a processing failure.
Destination failures also C<croak>; an atomic file replacement or final scalar
assignment protects the previous destination until commit.

Source and destination may name the same file or scalar. Snapshot source
bytes before editing, then commit completed output through atomic file
replacement or a final scalar assignment. Public handles and streams are not
supported; CLI stdout is a separate command-line concern.

The MD302 byte gate runs before editing or Base analysis. Invalid UTF-8
returns an incomplete Result containing the original raw bytes, zero attempts,
no edit history, and no diff. It never writes a destination, regardless of
MD302 severity or whether the rule is C<off>.

=head1 SEE ALSO

L<Markdown::Tidy>, L<Markdown::Tidy::Document>, L<Markdown::Tidy::Edit>,
L<Markdown::Tidy::Result>, L<Markdown::Tidy::Rules>

=cut
