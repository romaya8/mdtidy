package Markdown::Tidy::Rule::MD021;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD021',
        description           => 'Multiple spaces inside hashes on closed atx style header',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['no-multiple-space-closed-atx'],
        tags                  => ['headers', 'atx_closed', 'spaces'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $line_no = 0;
    for my $line (@$lines) {
        $line_no++;
        next if $doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no)
            || $doc->is_literal_line($line_no);

        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]*)(.*?)([ \t]*)((?<!\\)#+)([ \t]*)\z/) {
            my ($indent, $open_hashes, $ws1, $content, $ws2, $close_hashes, $trailing) =
                ($1, $2, $3, $4, $5, $6, $7);
            if (length($content) > 0 && (length($ws1) > 1 || length($ws2) > 1)) {
                push @diagnostics, {
                    rule       => 'MD021',
                    line       => $line_no,
                    column     => length($indent) + 1,
                    policy     => $self->default_policy,
                    message    => 'Multiple spaces inside hashes on closed atx style header.',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }
    }
    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @violations;
    my $line_no = 0;
    my $offset = 0;
    for my $line (@$lines) {
        $line_no++;
        my $len = length($line);
        if ($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no)
            || $doc->is_literal_line($line_no)) {
            $offset += $len;
            next;
        }

        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]*)(.*?)([ \t]*)((?<!\\)#+)([ \t]*)\z/) {
            my ($indent, $open_hashes, $ws1, $content, $ws2, $close_hashes, $trailing) =
                ($1, $2, $3, $4, $5, $6, $7);
            if (length($content) > 0 && (length($ws1) > 1 || length($ws2) > 1)) {
                if (length($ws1) > 1) {
                    my $start = $offset + length($indent) + length($open_hashes);
                    my $end   = $start + length($ws1);
                    push @violations, [$start, $end];
                }
                if (length($ws2) > 1) {
                    my $start = $offset + length($indent) + length($open_hashes) + length($ws1) + length($content);
                    my $end   = $start + length($ws2);
                    push @violations, [$start, $end];
                }
            }
        }
        $offset += $len;
    }

    my $delta = 0;
    for my $v (@violations) {
        my $cur_start = $v->[0] + $delta;
        my $cur_end   = $v->[1] + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD021',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => ' ',
            reason      => 'multiple spaces inside hashes on closed atx style header',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += 1 - ($v->[1] - $v->[0]);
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

Markdown::Tidy::Rule::MD021 - Multiple spaces inside hashes on closed atx style header

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD021->new;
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

Report closed ATX headings that have multiple spaces or tabs inside their
opening or closing hash sequences. Only lines with zero to three leading spaces,
one to six opening hash characters, heading text, and one or more closing hash
characters optionally followed by whitespace are checked. Lines inside fenced
code blocks and HTML blocks are ignored.

=head1 RULE METADATA

Rule ID: C<MD021>.

Alias: C<no-multiple-space-closed-atx>.

Tags: C<headers>, C<atx_closed>, C<spaces>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Replaces multiple spaces or tabs inside opening or closing hashes with one
space. Corrections use L<Markdown::Tidy::Edit> objects against the current
revision. Returns empty diagnostics and a C<continue> scheduler action.

=head1 CORRECTION LIMITS

Normalize spacing only inside opening or closing hashes of closed ATX headings
outside code blocks. Lines with four or more leading spaces or more than six
opening hash characters are not ATX headings and remain untouched.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
