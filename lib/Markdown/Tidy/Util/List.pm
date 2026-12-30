package Markdown::Tidy::Util::List;
use strict;
use warnings;
use utf8;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;

# "* * *" and "- - -" start like a bullet but are thematic breaks.
sub is_thematic_break {
    my ($text) = @_;
    return $text =~ /\A(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})\z/;
}

# Works on one line, so it cannot tell a list item from indented code.
sub container_prefix_length {
    my ($text) = @_;
    $text =~ /\A(?:[ \t]*(?:>|(?:[-+*]|[0-9]{1,9}[.)])(?=[ \t]|\z)))*/;
    return $+[0];
}

# Only an ordered list starting with 1 can interrupt a paragraph.
sub is_numeric_prose {
    my ($doc, $line_no, $marker) = @_;
    return $marker =~ /\A([0-9]+)[.)]\z/ && $1 != 1
        && ($doc->line_kind($line_no) // '') eq 'continuation' ? 1 : 0;
}

sub scan_list_items {
    my ($doc) = @_;
    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    # Identify front-matter line range if present
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my @items;
    my $line_no = 0;
    my $offset = 0;
    my @list_stack;
    my $prev_prefix = '';
    my $prev_line_has_text = 0;
    my $prev_blank_line = 0;

    for my $line (@$raw_lines) {
        $line_no++;
        my $len = length($line);
        if ($doc->is_protected_line($line_no)) {
            $offset += $len;
            @list_stack = ();
            ($prev_prefix, $prev_line_has_text, $prev_blank_line) = ('', 0, 0);
            next;
        }

        if ($line_no <= $fm_end_line || $doc->is_fenced_line($line_no) || $doc->is_literal_line($line_no)) {
            $offset += $len;
            $prev_line_has_text = 0;
            $prev_blank_line = 0;
            next;
        }

        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;

        # Thematic break check: 3 or more *, -, or _ with optional spaces and nothing else
        if ($text =~ /\A((?:[ ]{0,3}>[ ]?)*)[ ]*(?:(?:\*[ \t]*){3,}|(?:-[ \t]*){3,}|(?:_[ \t]*){3,})\z/) {
            @list_stack = ();
            $offset += $len;
            $prev_line_has_text = 0;
            $prev_blank_line = 0;
            next;
        }

        # Setext header underline check: --- or === following a text line
        if ($prev_line_has_text && $text =~ /\A((?:[ ]{0,3}>[ ]?)*)[ ]*(?:=+|-+)[ ]*\z/) {
            @list_stack = ();
            $offset += $len;
            $prev_line_has_text = 0;
            $prev_blank_line = 0;
            next;
        }

        # List item check: optional blockquote prefixes, optional indentation, marker (*+- or digits followed by . or )), whitespace or end of line
        if ($text =~ /\A((?:[ ]{0,3}>[ ]?)*)([ ]*)([*+-]|\d+[.)])(?:([ \t]+)(.*)|\z)/
            && !is_numeric_prose($doc, $line_no, "$3")) {
            my ($prefix, $indent, $marker, $spaces_after, $content) = ($1, $2, $3, $4 // '', $5 // '');
            if ($prefix ne $prev_prefix) {
                @list_stack = ();
                $prev_prefix = $prefix;
            }

            my $indent_len = length($indent);
            my $is_ordered = ($marker =~ /\A[*+-]\z/) ? 0 : 1;
            my $list_type  = $is_ordered ? 'ol' : 'ul';

            while (@list_stack > 1 && $indent_len < $list_stack[-2]{min_sublist_indent}) {
                pop @list_stack;
            }

            # A blank-separated type change at the same depth starts a new list.
            if (@list_stack && $prev_blank_line && $list_stack[-1]{type} ne $list_type
                && $indent_len < $list_stack[-1]{min_sublist_indent}) {
                pop @list_stack;
            }

            my $is_list_start = !@list_stack ? 1 : 0;
            my $is_sublist_start = 0;

            if ($is_list_start || $indent_len >= $list_stack[-1]{min_sublist_indent}) {
                $is_sublist_start = $is_list_start ? 0 : 1;
                my $marker_width = $is_ordered ? (length($marker) + 1) : 2;
                push @list_stack, {
                    base_indent        => $indent_len,
                    min_sublist_indent => $indent_len + $marker_width,
                    type               => $list_type,
                };
            }

            my $level = scalar(@list_stack);
            my $parent_indent = (@list_stack > 1) ? $list_stack[-2]{base_indent} : undef;
            my $parent_type   = (@list_stack > 1) ? $list_stack[-2]{type} : undef;
            my $marker_offset = $offset + length($prefix) + $indent_len;

            push @items, {
                line_no          => $line_no,
                line_offset      => $offset,
                prefix           => $prefix,
                indent           => $indent,
                indent_len       => $indent_len,
                marker           => $marker,
                marker_offset    => $marker_offset,
                marker_len       => length($marker),
                spaces_after     => $spaces_after,
                content          => $content,
                is_ordered       => $is_ordered,
                list_type        => $list_type,
                level            => $level,
                is_list_start    => $is_list_start,
                is_sublist_start => $is_sublist_start,
                parent_indent    => $parent_indent,
                parent_type      => $parent_type,
                raw_line         => $line,
            };

            $prev_line_has_text = 0;
            $prev_blank_line = 0;
        }
        # The possessive prefix keeps a quoted blank line from counting as text.
        elsif ($text =~ /\A(?:[ ]{0,3}>[ ]?)*+([ ]*)\S/) {
            if (length($1) == 0) {
                @list_stack = ();
            }
            $prev_line_has_text = 1;
            $prev_blank_line = 0;
        }
        else {
            # Blank line does not reset list stack
            $prev_line_has_text = 0;
            $prev_blank_line = 1;
        }

        $offset += $len;
    }

    return \@items;
}

1;

__END__

=encoding utf-8

=head1 NAME

Markdown::Tidy::Util::List - List item scanner and nesting level analyzer

=head1 SYNOPSIS

    use Markdown::Tidy::Util::List;

    my $items = Markdown::Tidy::Util::List::scan_list_items($document);
    for my $item (@$items) {
        printf("Line %d: level %d (%s) marker %s indent %d\n",
            $item->{line_no},
            $item->{level},
            $item->{list_type},
            $item->{marker},
            $item->{indent_len},
        );
    }

=head1 DESCRIPTION

C<Markdown::Tidy::Util::List> scans a L<Markdown::Tidy::Document> for ordered and
unordered list items. It skips front matter, fenced and indented code,
HTML blocks, thematic breaks, and Setext heading underlines, and tracks list nesting levels and
blockquote prefixes.

After a blank line, a change between ordered and unordered markers can start a
new list at the same depth. The scanner first closes any deeper lists. If the
item reaches the surviving list's minimum child indentation, it starts a
sublist instead.

In a blockquote, a line with only the quote markers is a blank line, and the
indentation of text counts after the markers and one optional space each.

=head1 FUNCTIONS

=head2 container_prefix_length($text)

Returns the length of the blockquote and list markers at the start of a line,
including the indentation before each of them, or 0 without such a marker. In
C<* b *> only the first star is a list marker, so the result is 1; in C<*b*> it
is 0.

=head2 is_thematic_break($text)

Returns true if a line without its indentation is a thematic break, such as
C<***> or C<- - ->.

=head2 is_numeric_prose($document, $line, $marker)

Returns 1 if a line that starts with the ordered-list marker C<$marker>, such as
C<1970.>, continues a paragraph, otherwise 0. In CommonMark, only an ordered list
starting with 1 can interrupt a paragraph. A line starting with C<1.> always
gives 0, also when it is indented so far that CommonMark reads it as prose: it is
likely meant as a nested list.

=head2 scan_list_items($document)

Analyzes the document bytes and returns an array reference of list item hashrefs.
Lines for which C<is_numeric_prose> returns 1 are ordinary text.

Each item contains:

=over 4

=item * C<line_no>: 1-based line number.

=item * C<line_offset>: Byte offset of line start.

=item * C<prefix>: Blockquote prefix string (e.g. C<E<gt> >).

=item * C<indent>: Leading whitespace indentation string.

=item * C<indent_len>: Indentation column count (length of C<indent>).

=item * C<marker>: List marker (e.g. C<*>, C<->, C<+>, C<1.>, C<1)>).

=item * C<marker_offset>: Byte offset of the marker.

=item * C<marker_len>: Byte length of the marker.

=item * C<spaces_after>: Whitespace string following the marker.

=item * C<content>: Text content following marker and spaces.

=item * C<is_ordered>: Boolean (1 if ordered, 0 if unordered).

=item * C<list_type>: C<'ol'> or C<'ul'>.

=item * C<level>: 1-based nesting depth.

=item * C<raw_line>: Full raw line including newline characters.

=back

=head1 SEE ALSO

L<Markdown::Tidy::Document>, L<Markdown::Tidy::Rule::MD004>, L<Markdown::Tidy::Rule::MD005>

=cut
