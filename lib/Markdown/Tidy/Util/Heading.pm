package Markdown::Tidy::Util::Heading;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::List;
use Markdown::Tidy::Util::Span;

sub front_matter_end_line {
    my ($source) = @_;
    my $raw_lines = Markdown::Tidy::Util::Bytes::lines(ref($source) ? $source->bytes : $source);
    return 0 unless @$raw_lines && $raw_lines->[0] =~ /\A---(?:\r\n|\r|\n)\z/;
    for my $i (1 .. $#$raw_lines) {
        return $i + 1 if $raw_lines->[$i] =~ /\A(?:---|\.\.\.)(?:\r\n|\r|\n)?\z/;
    }
    return 0;
}

sub extract_front_matter_title {
    my ($doc, $pattern) = @_;
    return unless defined $pattern;

    my $closing_line = front_matter_end_line($doc) or return;
    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    for my $i (1 .. $closing_line - 2) {
        my $line_content = $raw_lines->[$i];
        if ($line_content =~ $pattern) {
            my $title = $1 // $line_content;
            $title =~ s/\A\s+//;
            $title =~ s/\s+\z//;
            return {
                title => $title,
                level => 1,
                line  => $i + 1,
            };
        }
    }
    return;
}

sub find_headings {
    my ($doc, %options) = @_;
    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    # Payload fences are local to each region and cannot hide outside anchors.
    my $fences = $doc->fences;
    my @kind = map {$doc->line_kind($_)} 1 .. @$raw_lines;
    if ($options{include_protected}) {
        for my $p (@{$doc->protected_ranges}) {
            my $views = $doc->analyze(bytes => substr($doc->bytes, $p->{start_byte},
                $p->{end_byte} - $p->{start_byte}), revision => $doc->revision,
                ignore_protection => 1);
            @kind[$p->{first_line} - 1 .. $p->{last_line} - 1] = @{$views->{line_kinds}};
            for my $f (@{$views->{fences}}) {
                $_ += $p->{start_byte} for @{$f->{opener_span}};
                if ($f->{closer_span}) {$_ += $p->{start_byte} for @{$f->{closer_span}}}
                else {$f->{implicit_end_byte} += $p->{start_byte}}
                push @$fences, $f;
            }
        }
    }
    # Merged fence byte ranges; $next_fence is the first one ending after the line
    my $fence_ranges = Markdown::Tidy::Util::Span::merge_ranges(
        [map {Markdown::Tidy::Util::Span::fence_range($_)} @$fences]);
    my $next_fence = 0;

    my $fm_end_line = front_matter_end_line($doc);

    my @headings;
    my $offset = 0;
    my %used_slugs;

    for my $i (0 .. $#$raw_lines) {
        my $line_len = length($raw_lines->[$i]);
        my $line_num = $i + 1;
        my $line_start = $offset;
        $offset += $line_len;

        # Skip front matter
        next if $line_num <= $fm_end_line;
        next if !$options{include_protected} && $doc->is_protected_line($line_num);

        # Skip lines inside fences
        ++$next_fence
            while $next_fence < @$fence_ranges && $fence_ranges->[$next_fence][1] <= $line_start;
        next if $next_fence < @$fence_ranges && $fence_ranges->[$next_fence][0] <= $line_start;

        (my $text = $raw_lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;

        # Check ATX heading: 0-3 spaces, 1-6 '#', followed by space/tab or EOL
        if ($kind[$i] eq 'heading' && $text =~ /\A( {0,3})(#{1,6})(?:[ \t]+(.*?))??(?:\s+(#{1,6}))?\s*\z/) {
            my ($indent, $hashes, $content, $closing_hashes) = ($1, $2, $3, $4);
            my $level = length($hashes);
            my $style = defined($closing_hashes) ? 'atx_closed' : 'atx';
            my $heading_text = $content // '';
            $heading_text =~ s/\A\s+//;
            $heading_text =~ s/\s+\z//;

            push @headings, {
                level       => $level,
                style       => $style,
                line        => $line_num,
                column      => length($indent) + 1,
                byte_offset => $line_start,
                text        => $heading_text,
                raw         => $raw_lines->[$i],
                slug        => slug($heading_text, \%used_slugs),
            };
            next;
        }

        # Check Setext heading underline: line i is =+ or -+, below paragraph text
        if ($kind[$i] eq 'underline' && $text =~ /\A( {0,3})(=+|-+)\s*\z/) {
            my $level = substr($2, 0, 1) eq '=' ? 1 : 2;
            (my $heading_text = $raw_lines->[$i - 1]) =~ s/\s+\z//;

            # The marker of a list item is not part of the text.
            my $prefix = $kind[$i - 1] eq 'paragraph'
                ? Markdown::Tidy::Util::List::container_prefix_length($heading_text) : 0;
            $heading_text =~ s/\A.{$prefix}\s*//;

            push @headings, {
                level          => $level,
                style          => 'setext',
                line           => $i,
                column         => $+[0] + 1,
                byte_offset    => $line_start - length($raw_lines->[$i - 1]),
                underline_line => $line_num,
                text           => $heading_text,
                raw            => $raw_lines->[$i - 1] . $raw_lines->[$i],
                slug           => slug($heading_text, \%used_slugs),
            };
        }
    }

    return \@headings;
}

sub slug {
    my ($text, $used) = @_;
    $used //= {};

    my $decoded = eval { decode('UTF-8', $text, FB_CROAK) } // $text;
    my $slug = lc($decoded // '');
    $slug =~ s/[^\p{L}\p{N}\s_-]//g;
    $slug =~ s/\A\s+//;
    $slug =~ s/\s+\z//;
    $slug =~ s/\s+/-/g;

    return '' if $slug eq '';

    if (!exists $used->{$slug}) {
        $used->{$slug} = 1;
        return $slug;
    }

    my $n = 1;
    while (exists $used->{"$slug-$n"}) {
        $n++;
    }
    my $candidate = "$slug-$n";
    $used->{$candidate} = 1;
    return $candidate;
}

1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Util::Heading - shared ATX and Setext heading analysis

=head1 DESCRIPTION

Parse ATX and Setext headings from a L<Markdown::Tidy::Document>, extract
front-matter titles, and compute heading slugs using the project convention.

=head1 FUNCTIONS

=head2 find_headings($document, include_protected => $boolean)

An underline counts only directly below paragraph text of the same list item, so
C<===> after a list item, a quote, a thematic break or another heading is plain
text. HTML blocks and indented code contain no headings. The line kinds come from
L<Markdown::Tidy::Document/line_kind($line)>. Headings in blockquotes, on the
line of a list marker, or indented by four or more columns in a list item are not
found.

Protected headings are excluded by default for lint and style inference.
MD305 requests C<include_protected> for anchor extraction; payload fences are
parsed separately within each region so they cannot hide outside headings.

Return an array reference of heading descriptors in document order. Each
descriptor contains:

=over 4

=item * C<level>: heading level (1-6)

=item * C<style>: C<atx>, C<atx_closed>, or C<setext>

=item * C<line>: 1-based line number (for Setext, the text line)

=item * C<column>: 1-based character column

=item * C<byte_offset>: starting byte offset of heading

=item * C<text>: trimmed heading text

=item * C<slug>: unique anchor slug

=back

=head2 front_matter_end_line($document_or_bytes)

Return the 1-based line number of the closing C<---> or C<...> delimiter when
line 1 is C<--->, or 0 when the document has no terminated YAML front matter.
The opening delimiter must be followed by LF, CRLF, or CR; the closing delimiter
may be followed by LF, CRLF, CR, or end of file. C<find_headings> skips lines up
to and including this line. Base passes a byte snapshot directly when analyzing
candidate edits; ordinary rule callers pass the Document.

=head2 extract_front_matter_title($document, $pattern)

If YAML front matter is present and contains a line matching C<$pattern>,
return a hash reference with C<title>, C<level> (1), and C<line>.

=head2 slug($text, [\%used_slugs])

Lowercase heading text, remove characters other than Unicode letters, numbers,
whitespace, underscores, and hyphens, then trim whitespace and replace remaining
whitespace runs with hyphens. Disambiguate duplicate nonempty slugs with numeric
suffixes. This is a project convention; renderer-generated IDs may differ.

=cut

