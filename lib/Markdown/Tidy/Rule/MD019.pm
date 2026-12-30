package Markdown::Tidy::Rule::MD019;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD019',
        description           => 'Multiple spaces after hash on atx style header',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['no-multiple-space-atx'],
        tags                  => ['headers', 'atx', 'spaces'],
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
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]{2,})([^ \t].*)\z/) {
            my ($indent, $hashes) = ($1, $2);
            push @diagnostics, {
                rule       => 'MD019',
                line       => $line_no,
                column     => length($indent) + 1,
                policy     => $self->default_policy,
                message    => 'Multiple spaces after hash on atx style header.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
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
        if ($text =~ /\A( {0,3})(#{1,6})(?!#)([ \t]{2,})([^ \t].*)\z/) {
            my ($indent, $hashes, $spaces) = ($1, $2, $3);
            my $start_byte = $offset + length($indent) + length($hashes);
            my $end_byte   = $start_byte + length($spaces);
            push @violations, [$start_byte, $end_byte];
        }
        $offset += $len;
    }

    my $delta = 0;
    for my $v (@violations) {
        my $cur_start = $v->[0] + $delta;
        my $cur_end   = $v->[1] + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD019',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => ' ',
            reason      => 'multiple spaces after hash on atx style header',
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

Markdown::Tidy::Rule::MD019 - Multiple spaces after hash on atx style header

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD019->new;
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

Report ATX headings with two or more spaces or tabs separating the opening
hash sequence from heading text. Only lines with zero to three leading spaces
and one to six hash characters followed by two or more spaces or tabs before
non-whitespace content are checked. Lines inside fenced code blocks
and HTML blocks are ignored.

=head1 RULE METADATA

Rule ID: C<MD019>.

Alias: C<no-multiple-space-atx>.

Tags: C<headers>, C<atx>, C<spaces>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Replaces multiple spaces or tabs between opening hashes and heading text
with one space. Corrections use L<Markdown::Tidy::Edit> objects against the
current revision. Returns empty diagnostics and a C<continue> scheduler action.

=head1 CORRECTION LIMITS

Normalize spacing only after opening hashes of ATX headings outside code blocks.
Lines with four or more leading spaces or more than six hash characters are not
ATX headings and remain untouched.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
