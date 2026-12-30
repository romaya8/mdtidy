package Markdown::Tidy::Rule::MD020;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD020',
        description           => 'No space inside hashes on closed atx style header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-missing-space-closed-atx'],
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
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]*)(.*?)([ \t]*)((?<![\\#])#+)([ \t]*)\z/) {
            my ($indent, $open_hashes, $ws1, $content, $ws2, $close_hashes, $trailing) =
                ($1, $2, $3, $4, $5, $6, $7);
            if (length($content) > 0 && length($ws1) == 0) {
                push @diagnostics, {
                    rule       => 'MD020',
                    line       => $line_no,
                    column     => length($indent) + 1,
                    policy     => $self->default_policy,
                    message    => 'No space inside hashes on closed atx style header.',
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
    my @insertions;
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
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]*)(.*?)([ \t]*)((?<![\\#])#+)([ \t]*)\z/) {
            my ($indent, $open_hashes, $ws1, $content, $ws2, $close_hashes, $trailing) =
                ($1, $2, $3, $4, $5, $6, $7);
            if (length($content) > 0 && length($ws1) == 0) {
                if (length($ws1) == 0) {
                    push @insertions, $offset + length($indent) + length($open_hashes);
                }
                if (length($ws2) == 0) {
                    push @insertions, $offset + length($indent) + length($open_hashes) + length($ws1) + length($content);
                }
            }
        }
        $offset += $len;
    }

    my $delta = 0;
    for my $pos (@insertions) {
        my $cur_pos = $pos + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD020',
            revision    => $doc->revision,
            start_byte  => $cur_pos,
            end_byte    => $cur_pos,
            replacement => ' ',
            reason      => 'no space inside hashes on closed atx style header',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += 1;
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

Markdown::Tidy::Rule::MD020 - No space inside hashes on closed atx style header

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD020->new;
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

Report closed ATX headings that lack whitespace after their opening hash
sequence, such as C<#Heading#>. Only lines with zero to three leading spaces, one
to six opening hash characters, heading text, and one or more closing hash
characters optionally followed by whitespace are checked. Lines inside fenced
code blocks and HTML blocks are ignored.

When the opening hashes are followed by whitespace, the line is already a
CommonMark heading, and trailing hashes without a preceding space belong to the
heading text: C<## C#> and C<# foo#> are not reported. A hash run preceded by a
backslash or another hash, as in C<### foo \###>, is not a closing sequence.

=head1 RULE METADATA

Rule ID: C<MD020>.

Alias: C<no-missing-space-closed-atx>.

Tags: C<headers>, C<atx_closed>, C<spaces>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Inserts a single space after the opening hashes and, where missing, before
the closing hashes. Corrections use L<Markdown::Tidy::Edit> objects against
the current revision. Returns empty diagnostics and a C<continue> scheduler
action.

=head1 CORRECTION LIMITS

Add spacing only inside opening or closing hashes of closed ATX headings outside
code blocks. Lines with four or more leading spaces or more than six opening hash
characters are not ATX headings and remain untouched.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
