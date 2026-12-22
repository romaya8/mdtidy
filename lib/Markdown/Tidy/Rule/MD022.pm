package Markdown::Tidy::Rule::MD022;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD022',
        description           => 'Headers should be surrounded by blank lines',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['blanks-around-headers'],
        tags                  => ['headers', 'blank_lines'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $headings  = Markdown::Tidy::Util::Heading::find_headings($doc);
    my @diagnostics;

    my $total_lines = scalar(@$raw_lines);

    for my $h (@$headings) {
        my $has_prev_blank = 1;
        if ($h->{line} > 1) {
            my $prev_line = $raw_lines->[$h->{line} - 2];
            $has_prev_blank = ($prev_line =~ /\A[ \t]*(?:\r\n|\r|\n)?\z/);
        }

        my $last_line = ($h->{style} eq 'setext') ? $h->{underline_line} : $h->{line};
        my $has_next_blank = 1;
        if ($last_line < $total_lines) {
            my $next_line = $raw_lines->[$last_line];
            $has_next_blank = ($next_line =~ /\A[ \t]*(?:\r\n|\r|\n)?\z/);
        }

        if (!$has_prev_blank || !$has_next_blank) {
            push @diagnostics, {
                rule       => 'MD022',
                line       => $h->{line},
                column     => $h->{column},
                policy     => $self->default_policy,
                message    => 'Headers should be surrounded by blank lines.',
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
    my $diagnostics = $self->check(%args);
    my @tidy_diagnostics;
    for my $d (@$diagnostics) {
        push @tidy_diagnostics, {
            %$d,
            correction => {
                status  => 'unavailable',
                message =>
                    'Automatic repair is unavailable; inserting blank lines around headings requires layout review.',
            },
        };
    }
    return {
        diagnostics => \@tidy_diagnostics,
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD022 - Headers should be surrounded by blank lines

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD022->new;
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

Report ATX and Setext headings that are not surrounded by blank lines. A heading
must be preceded by a blank line unless it starts on line 1, and followed by a
blank line unless it ends at the last line of the document. For Setext headings,
the trailing blank line check evaluates the line after the underline line.
Lines containing solely spaces, tabs, or line breaks count as blank lines.
Headings inside fenced code blocks are ignored.

=head1 RULE METADATA

Rule ID: C<MD022>.

Alias: C<blanks-around-headers>.

Tags: C<headers>, C<blank_lines>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics marked with C<unavailable> correction status and
action C<continue>. Automatic repair is unavailable because inserting blank
lines around headings requires layout review to avoid altering adjacent list
items or containers.

=head1 CORRECTION LIMITS

Automatic correction is unavailable. Inserting blank lines around headings
requires layout review to verify list membership and container boundaries.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
