package Markdown::Tidy::Rule::MD037;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::List;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD037',
        description           => 'Spaces inside emphasis markers',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-space-in-emphasis'],
        tags                  => ['whitespace', 'emphasis'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Span::masked_prose_lines($doc, 'x');

    # Identify front-matter line range
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my @diagnostics;
    my $line_no = 0;

    for my $str (@$lines) {
        $line_no++;
        if ($line_no <= $fm_end_line || ($doc->is_protected_line($line_no) || Markdown::Tidy::Util::Span::is_fenced_line($doc, $line_no))
            || $doc->is_literal_line($line_no)) {
            next;
        }

        # Exclude lines with escaped emphasis markers in prose.
        if ($str =~ /\\[*_]/) {
            next;
        }

        # "**  **" is a thematic break, not emphasis around spaces.
        next if $str =~ /\A\s*(.*)\z/s && Markdown::Tidy::Util::List::is_thematic_break($1);

        # The star of a list item is not an opening marker; keep the columns.
        my $prefix = Markdown::Tidy::Util::List::container_prefix_length($str);
        my $text = (' ' x $prefix) . substr($str, $prefix);

        my $has_violation = 0;
        my $col = 1;

        if ($text =~ /(?:^|\s)(\*\*?|__?)\s[^\n*_]+?\1/) {
            $has_violation = 1;
            $col = $-[1] + 1;
        }
        elsif ($text =~ /(?:\A|\s)(\*\*?|__?)[^\n*_]+?\s\1(?:\s|\z|[.,;:!?])/) {
            $has_violation = 1;
            $col = $-[1] + 1;
        }

        if ($has_violation) {
            push @diagnostics, {
                rule       => 'MD037',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Spaces inside emphasis markers',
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
                message => 'Automatic repair is unavailable; spaces inside emphasis require editorial review.',
            },
        };
    }
    return {
        action      => 'continue',
        diagnostics => \@tidy_diagnostics,
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD037 - Spaces inside emphasis markers

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD037->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects whitespace immediately inside matched emphasis markers such as
C<* text *> or C<** text **> in a sentence. A star that starts a list item is
not an emphasis marker, but the text of the item is checked. A thematic break
such as C<**  **> is not reported.

Initial YAML front matter, recognized fences, indented code, and HTML blocks are
excluded. The check masks recognized inline code spans across all the
lines they cover, along with opaque constructs such as inline HTML tags
and link destinations. It checks the whitespace in surrounding prose.
An escaped asterisk or underscore in the prose causes the line to be
skipped. The rule returns at most one finding per line.

Automatic correction is unavailable because the intended emphasis requires
editorial review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
