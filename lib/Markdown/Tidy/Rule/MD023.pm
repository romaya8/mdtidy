package Markdown::Tidy::Rule::MD023;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD023',
        description           => 'Headers must start at the beginning of the line',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['header-start-left'],
        tags                  => ['headers', 'spaces'],
        parameters            => {},
    };
}

# Column width of leading whitespace (tabs advance to the next multiple of 4)
# and the byte length covering exactly $want columns, or undef when a tab
# straddles that boundary.
sub _columns {
    my ($ws, $want) = @_;
    my ($col, $bytes_at) = (0, defined($want) && $want == 0 ? 0 : undef);
    for my $i (0 .. length($ws) - 1) {
        $col = substr($ws, $i, 1) eq "\t" ? $col + 4 - $col % 4 : $col + 1;
        $bytes_at = $i + 1 if defined($want) && $col == $want;
    }
    return ($col, $bytes_at);
}

# Scan lines with enough container context to tell misplaced headings apart
# from indented code, headings nested in list items, and HTML block content.
sub _find_violations {
    my ($self, $doc) = @_;

    my $raw_lines   = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my @line_offsets;
    my $offset = 0;
    for my $line (@$raw_lines) {
        push @line_offsets, $offset;
        $offset += length($line);
    }

    my (@violations, @items, $html, $prev);
    for my $i (0 .. $#$raw_lines) {
        my $line_no = $i + 1;
        if (   $line_no <= $fm_end_line
            || $doc->is_protected_line($line_no)
            || $doc->is_fenced_line($line_no))
        {
            $prev = undef;
            next;
        }
        (my $text = $raw_lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;
        if ($text =~ /\A[ \t]*\z/) {
            undef $html if $html && $html ne '-->';
            $prev = {blank => 1};
            next;
        }
        if ($html) {
            undef $html if $html eq '-->' && index($text, '-->') >= 0;
            $prev = undef;
            next;
        }

        my ($ws)   = $text =~ /\A([ \t]*)/;
        my ($cols) = _columns($ws);
        pop @items while @items && $cols < $items[-1];
        my $base = @items ? $items[-1] : 0;
        my $rel  = $cols - $base;
        my $rest = substr($text, length $ws);

        my $current = {rel => $rel, base => $base, ws => $ws, i => $i};
        if ($rel < 4 && $rest =~ /\A([*+-]|[0-9]{1,9}[.)])([ \t]+|\z)/) {
            my ($marker, $gap) = ($1, $2);
            my ($gap_cols) = _columns($gap);
            $gap_cols = 1 if $gap_cols > 4 || $gap_cols == 0;
            push @items, $cols + length($marker) + $gap_cols;
            $prev = undef;
            next;
        }
        if ($rel < 4 && $rest =~ /\A<(!--|[A-Za-z\/!?])/) {
            # Comments end at -->, even on the opening line; other blocks at a blank line.
            if ($1 ne '!--') {$html = 'blank'}
            elsif (index($rest, '-->') < 0) {$html = '-->'}
            $prev = undef;
            next;
        }

        if ($rest =~ /\A#{1,6}(?:[ \t]|\z)/) {
            $self->_violation(\@violations, $current, \@line_offsets) if $rel > 0 && $rel < 4;
            $prev = undef;
            next;
        }
        if ($prev && !$prev->{blank} && $rest =~ /\A(?:=+|-+)[ \t]*\z/ && $rel < 4) {
            $self->_violation(\@violations, $prev, \@line_offsets) if $prev->{rel} > 0;
            $self->_violation(\@violations, $current, \@line_offsets) if $rel > 0;
            $prev = undef;
            next;
        }
        $prev = $rel < 4 ? $current : undef;
    }

    @violations = sort {$a->{start_byte} <=> $b->{start_byte}} @violations;
    return \@violations;
}

sub _violation {
    my ($self, $violations, $line, $line_offsets) = @_;
    my (undef, $base_bytes) = _columns($line->{ws}, $line->{base});
    return unless defined $base_bytes;
    my $start = $line_offsets->[$line->{i}];
    push @$violations, {
        line       => $line->{i} + 1,
        start_byte => $start + $base_bytes,
        end_byte   => $start + length($line->{ws}),
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $violations = $self->_find_violations($doc);
    my @diagnostics;
    for my $v (@$violations) {
        push @diagnostics, {
            rule       => 'MD023',
            line       => $v->{line},
            column     => 1,
            policy     => $self->default_policy,
            message    => 'Headers must start at the beginning of the line.',
            correction => {
                status  => 'not-requested',
                message => undef,
            },
        };
    }
    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $violations = $self->_find_violations($doc);
    my $delta = 0;
    for my $v (@$violations) {
        my $cur_start = $v->{start_byte} + $delta;
        my $cur_end   = $v->{end_byte} + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD023',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => '',
            reason      => 'headers must start at the beginning of the line',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += 0 - ($v->{end_byte} - $v->{start_byte});
    }

    return {
        diagnostics => [],
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD023 - Headers must start at the beginning of the line

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD023->new;
    my $check_result = $rule->check(
        document => $document,
        params   => $params,
    );

    my $tidy_result = $rule->tidy(
        document => $document,
        params   => $params,
    );

See L<Markdown::Tidy::Rules> for the result and policy contract.

=head1 CHECK

Report ATX and Setext headings that have one to three columns of leading
whitespace before heading markers or heading text. Check ATX headings matching
one to six hash characters followed by whitespace or the end of the line. Check
Setext headings where either the text line or the underline line is indented.
Ignore lines inside code fences, HTML blocks, and YAML front matter.

Indentation is measured relative to the enclosing list item, so a heading
aligned with its item's content is correctly placed. Tabs advance to the next
multiple of four columns. Four or more relative columns make an indented code
block or a paragraph continuation, not a heading, and are not reported. HTML
blocks end at a blank line; HTML comments end at C<< --> >>.

=head1 RULE METADATA

Rule ID: C<MD023>.

Alias: C<header-start-left>.

Tags: C<headers>, C<spaces>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Removes the excess indentation from the detected heading text and Setext
underline lines, keeping the indentation that places them in their list item.
Corrections use L<Markdown::Tidy::Edit> objects against the current revision.
Returns empty diagnostics and a C<continue> scheduler action.

=head1 CORRECTION LIMITS

Strip excess leading whitespace only from lines identified as ATX or Setext
headings outside code fences, HTML blocks, and YAML front matter. Preserve
indentation on non-heading lines and block containers. A finding whose
indentation contains a tab straddling the list-item column is not reported.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
