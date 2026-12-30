package Markdown::Tidy::Util::Span;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;

# Fence ranges in document order. Document fences never overlap, so lookups
# binary-search them unmerged (touching fences stay distinct for empty spans);
# any other input is merged to keep the search valid.
sub _fence_ranges {
    my ($doc) = @_;
    return $doc->_derived(
        fence_ranges => sub {
            my @ranges = map {fence_range($_)} @{$_[0]->{fences}};
            return (grep {$ranges[$_][0] < $ranges[$_ - 1][1]} 1 .. $#ranges)
                ? merge_ranges(\@ranges)
                : \@ranges;
        }
    );
}

sub fence_range {
    my ($fence) = @_;
    return [$fence->{opener_span}[0],
        defined($fence->{closer_span}) ? $fence->{closer_span}[1] : $fence->{implicit_end_byte}];
}

# Index of the first range whose end is after $pos, in sorted disjoint ranges.
sub _first_end_after {
    my ($ranges, $pos) = @_;
    my ($lo, $hi) = (0, scalar @$ranges);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi) / 2);
        if   ($ranges->[$mid][1] > $pos) {$hi = $mid}
        else                             {$lo = $mid + 1}
    }
    return $lo;
}

sub overlaps {
    my ($ranges, $start, $end) = @_;
    my $i = _first_end_after($ranges, $start);
    return $i < @$ranges && $ranges->[$i][0] < $end ? 1 : 0;
}

sub is_fenced_byte {
    my ($doc, $offset) = @_;
    return overlaps(_fence_ranges($doc), $offset, $offset + 1);
}

sub is_fenced_line {
    my ($doc, $line) = @_;
    my $fenced = $doc->_derived(
        fenced_lines => sub {
            my ($offset, @fenced) = (0);
            for my $text (@{Markdown::Tidy::Util::Bytes::lines($doc->bytes)}) {
                push @fenced, is_fenced_byte($doc, $offset);
                $offset += length($text);
            }
            return \@fenced;
        }
    );
    return 0 unless defined($line) && $line >= 1 && $line <= @$fenced && $line == int($line);
    return $fenced->[$line - 1];
}

sub is_fenced_span {
    my ($doc, $start, $end) = @_;
    return overlaps(_fence_ranges($doc), $start, $end);
}

sub merge_ranges {
    my ($ranges) = @_;
    my @merged;
    for my $r (sort {$a->[0] <=> $b->[0]} @$ranges) {
        if (@merged && $r->[0] <= $merged[-1][1]) {
            $merged[-1][1] = $r->[1] if $r->[1] > $merged[-1][1];
        }
        else {
            push @merged, [@$r[0, 1]];
        }
    }
    return \@merged;
}

sub _pos_to_line_col {
    my ($target_pos, $starts) = @_;
    my ($lo, $hi) = (0, $#$starts);
    while ($lo < $hi) {
        my $mid = int(($lo + $hi + 1) / 2);
        if   ($starts->[$mid] <= $target_pos) {$lo = $mid}
        else                                  {$hi = $mid - 1}
    }
    return ($lo + 1, $target_pos - $starts->[$lo] + 1);
}

sub find_code_spans {
    my ($doc) = @_;
    return [map {+{%$_}} @{_code_spans($doc)}];
}

sub _code_spans {
    my ($doc) = @_;
    return _inline_analysis($doc)->{code_spans};
}

sub _inline_analysis {
    my ($doc) = @_;
    return $doc->_derived(inline_analysis => sub {_scan_inline_ranges($doc, $_[0])});
}

my $link_destination = qr{<[^<>\r\n\\]*+>|[^\x00-\x20()<>\\]++};
my $link_title = qr{
    "(?:[^"\\\r\n]++|\\[^\r\n])*+"
    | '(?:[^'\\\r\n]++|\\[^\r\n])*+'
    | \((?:[^()\\\r\n]++|\\[^\r\n])*+\)
}x;
my $destination_with_title = qr{$link_destination(?:[\t ]+$link_title)?};
my $reference_definition = qr{
    [ ]{0,3}\[[\t ]*[^\s\[\]\\][^\[\]\\\r\n]*+\]:[\t ]*
    $destination_with_title[\t ]*
}x;
my $tag_name = qr{[a-zA-Z][a-zA-Z0-9-]*+};
my $attribute = qr{
    [\t ]+[a-zA-Z_:][a-zA-Z0-9_.:-]*+
    (?:[\t ]*=[\t ]*(?:"[^"\r\n]*+"|'[^'\r\n]*+'|[^\x00-\x20"'=<>`]++))?
}x;
my $angle_token = qr{
    <(?:https?://[^\x00-\x20<>]++|/$tag_name[\t ]*|$tag_name$attribute*+[\t ]*/?)>
}xi;

sub _inline_ranges {
    my ($text) = @_;
    my @runs;
    push @runs, [$-[0], $+[0]] while $text =~ /`+/g;

    # Keep both opener widths. An escape may leave all but the first tick
    # of a run in prose, while code can close on the complete run.
    my (%next_end, %end_for);
    for my $run (reverse @runs) {
        my ($start, $end) = @$run;
        my $width = $end - $start;
        $end_for{$start} = $next_end{$width} if exists $next_end{$width};
        $end_for{$start + 1} = $next_end{$width - 1} if exists $next_end{$width - 1};
        $next_end{$width} = $end;
    }
    my @ranges;
    # Only definitions at the start of the region can precede paragraph text.
    pos($text) = 0;
    while ($text =~ /\G($reference_definition)(?:\r\n|\r|\n|\z)/gc) {
        push @ranges, [$-[1], $+[1]];
    }

    my @open_brackets;
    while ($text =~ /\\[[:punct:]]|([<\[\]]|`+)/ag) {
        my $token = $1;
        next unless defined $token;
        my $start = $-[0];
        if ($token eq '<') {
            pos($text) = $start;
            if ($text =~ /\G$angle_token/gc) {
                push @ranges, [$start, $+[0]];
            }
            else {
                pos($text) = $start + 1;
            }
        }
        elsif ($token eq '[') {
            push @open_brackets, $start;
        }
        elsif ($token eq ']') {
            next unless @open_brackets;
            my $label_start = pop @open_brackets;
            # Leave the label and parentheses visible to link checks.
            if ($text =~ /\G\(([\t ]*(?:$destination_with_title)?[\t ]*)\)/gc) {
                push @ranges, [$-[1], $+[1], undef, $label_start] if $+[1] > $-[1];
                @open_brackets = ();
            }
        }
        elsif (my $end = $end_for{$start}) {
            push @ranges, [$start, $end, length($token)];
            pos($text) = $end;
        }
    }
    return \@ranges;
}

sub _scan_inline_ranges {
    my ($doc, $views) = @_;
    my $bytes = $doc->bytes;

    my @line_starts = (0);
    push @line_starts, pos($bytes) while $bytes =~ /\r\n|\r|\n/g;

    my (@spans, @prose_masks, @code_and_multiline_link_masks);
    my $line_index = 0;
    for my $region (@{$views->{inline_regions}}) {
        my ($start, $end) = @$region;
        my $text = substr($bytes, $start, $end - $start);
        for my $range (@{_inline_ranges($text)}) {
            my ($run_start, $run_end, $run_len, $label_start) = @$range;
            my $mask = {start_byte => $start + $run_start, end_byte => $start + $run_end};
            push @prose_masks, $mask;
            if (defined $label_start) {
                # The closing bracket and destination are on the same line.
                ++$line_index while $line_index < $#line_starts
                    && $line_starts[$line_index + 1] <= $mask->{start_byte};
                push @code_and_multiline_link_masks, $mask
                    if $start + $label_start < $line_starts[$line_index];
            }
            next unless defined $run_len;
            push @code_and_multiline_link_masks, $mask;

            my $raw     = substr($text, $run_start, $run_end - $run_start);
            my $content = substr($raw, $run_len, length($raw) - 2 * $run_len);

            # CommonMark stripping of single leading/trailing space
            $content = substr($content, 1, -1) if $content =~ /\A .* \z/s && $content =~ /[^ \r\n]/;

            my ($line, $column) = _pos_to_line_col($start + $run_start, \@line_starts);
            push @spans, {
                %$mask,
                opener_len => $run_len,
                line       => $line,
                column     => $column,
                text       => $content,
                raw        => $raw,
            };
        }
    }

    return {
        code_spans                    => \@spans,
        prose_masks                   => \@prose_masks,
        code_and_multiline_link_masks => \@code_and_multiline_link_masks,
    };
}

sub is_in_code_span {
    my ($doc, $offset) = @_;
    my $ranges = $doc->_derived(
        code_span_ranges => sub {
            [map {[$_->{start_byte}, $_->{end_byte}]} @{_code_spans($doc)}];
        }
    );
    return overlaps($ranges, $offset, $offset + 1);
}

sub mask_escaped_brackets {
    my ($text) = @_;
    # Consume every escape, so that the second backslash of a pair escapes nothing.
    $text =~ s{\\([[:punct:]])}{$1 eq '[' || $1 eq ']' ? 'xx' : "\\$1"}age;
    return $text;
}

sub masked_code_lines {
    my ($doc, $fill, $lines) = @_;
    return _masked_lines($doc, $fill, _code_spans($doc), $lines);
}

sub masked_code_and_multiline_link_lines {
    my ($doc, $fill, $lines) = @_;
    return _masked_lines($doc, $fill, _inline_analysis($doc)->{code_and_multiline_link_masks}, $lines);
}

sub masked_prose_lines {
    my ($doc, $fill) = @_;
    return _masked_lines($doc, $fill, _inline_analysis($doc)->{prose_masks});
}

sub _masked_lines {
    my ($doc, $fill, $spans, $lines) = @_;
    $lines //= Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my ($offset, $i) = (0, 0);
    my @masked;

    for my $raw_line (@$lines) {
        my $next_offset = $offset + length($raw_line);
        (my $line = $raw_line) =~ s/(?:\r\n|\r|\n)\z//;
        my $end = $offset + length($line);
        my $cursor = $offset;
        my $masked = '';

        while ($i < @$spans && $spans->[$i]{start_byte} < $end) {
            my $span = $spans->[$i];
            my $start = $span->{start_byte} > $offset ? $span->{start_byte} : $offset;
            my $stop  = $span->{end_byte} < $end ? $span->{end_byte} : $end;
            $masked .= substr($line, $cursor - $offset, $start - $cursor);
            my $code = substr($line, $start - $offset, $stop - $start);
            $masked .= $fill x length(decode('UTF-8', $code, FB_CROAK));
            $cursor = $stop;
            last if $span->{end_byte} > $end;
            ++$i;
        }

        $masked .= substr($line, $cursor - $offset);
        push @masked, decode('UTF-8', $masked, FB_CROAK);
        $offset = $next_offset;
    }
    return \@masked;
}

1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Util::Span - inline code span and fenced code overlap utilities

=head1 DESCRIPTION

Utility functions for detecting inline backtick code spans and querying
code fence overlaps in a L<Markdown::Tidy::Document>.

Results are computed once per document revision through
L<Markdown::Tidy::Document/_derived>. Fence and code span lookups use binary
search, so queries are cheap to repeat for every line of a document.

=head1 FUNCTIONS

=head2 is_fenced_byte($document, $byte_offset)

Return true if the byte offset falls inside any code fence block.

=head2 is_fenced_line($document, $line_number)

Return true if the physical line falls inside any code fence block.

=head2 is_fenced_span($document, $start_byte, $end_byte)

Return true if the half-open byte span overlaps with any code fence block.

=head2 fence_range($fence)

Return the half-open C<[start, end]> byte range of a fence descriptor from
L<Markdown::Tidy::Document/fences>: from the opener to the end of the closer,
or to the implicit end of an unterminated fence.

=head2 overlaps($ranges, $start, $end)

Return 1 if the half-open span C<[$start, $end)> overlaps any range in
C<$ranges>, otherwise 0. The ranges must be half-open C<[start, end]> pairs,
sorted and disjoint, as returned by C<merge_ranges>; the lookup is a binary
search. A point C<$offset> is tested as the span C<[$offset, $offset + 1)>.
An empty span C<[$p, $p)> counts only when C<$p> lies strictly inside a
range, so touching ranges give different results unmerged and merged.

=head2 merge_ranges($ranges)

Return a new array reference of half-open C<[start, end]> ranges sorted by
start, with overlapping and touching ranges merged. The input is not
modified. Use it to test ascending positions against many ranges with a
forward-moving index.

=head2 find_code_spans($document)

Return an array reference of inline code span descriptors in document order.
Each descriptor contains C<start_byte>, C<end_byte>, C<opener_len>, C<line>,
C<column>, C<text>, and C<raw>. The descriptors are copies; changing them
does not affect later calls.

Spans can cross physical line endings within a recognized paragraph.
Delimiters pair within the inline regions identified by Base, so
an unmatched delimiter cannot consume one in a later recognized block.
A backslash-escaped backtick in prose cannot open a span. Backslashes
inside a span are literal.

Single-line HTTP(S) autolinks, inline HTML tags, and simple link
destinations with optional titles consume their backticks when encountered
in prose. Link labels remain eligible for inline code. The scan also skips
simple reference definitions at the start of an inline region.

=head2 is_in_code_span($document, $byte_offset)

Return true if the byte offset falls inside an inline code span.

=head2 mask_escaped_brackets($text)

Return a copy of the text with each backslash-escaped square bracket replaced
by two ordinary characters. The brackets that remain can delimit a link, and
all character columns stay the same. Read labels and destinations from the
original text at the matched offsets.

=head2 masked_code_lines($document, $fill, $lines)

Return decoded physical lines without their terminators. Replace each
character in recognized code spans with one copy of the ASCII fill
character, preserving character columns in the rest of each line. An
optional C<$lines> contains the document's raw physical lines, including
their terminators, as returned by C<Markdown::Tidy::Util::Bytes::lines>.
The passed lines remain unchanged.

=head2 masked_code_and_multiline_link_lines($document, $fill, $lines)

Mask code spans and recognized destinations with multiline link labels.
Preserve link labels, parentheses, and the character columns of surrounding
prose. The optional C<$lines> argument is the raw physical lines.

=head2 masked_prose_lines($document, $fill)

Apply the same projection to code spans and recognized opaque inline
constructs. Preserve link labels, parentheses, and surrounding prose for
text checks.

=cut

