package Markdown::Tidy::Rule::MD011;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD011',
        description           => 'Reversed link syntax',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-reversed-links'],
        tags                  => ['links'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    # A link bracket is never inside code, but its text or destination can be.
    my $lines = Markdown::Tidy::Util::Span::masked_code_lines($doc, 'x');

    my @diagnostics;
    my $line_no = 0;

    for my $str (@$lines) {
        $line_no++;
        next if $doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no)
            || $doc->is_literal_line($line_no);

        while ($str =~ /\([^)\n]+\)\[[^\]\^\n]+\]/g) {
            push @diagnostics, {
                rule       => 'MD011',
                line       => $line_no,
                column     => $-[0] + 1,
                policy     => $self->default_policy,
                message    => 'Reversed link syntax',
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
                message => 'Automatic repair is unavailable; reversed links require manual review.',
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

Markdown::Tidy::Rule::MD011 - Reversed link syntax

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD011->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects likely reversed links written as C<(text)[destination]>, including
C<(https://example.com)[example]>. Fenced code, indented code and HTML blocks,
including comments, are ignored, and so are parentheses and brackets inside
recognized code spans: C<(`(c d)[3]`)> is no link, C<(`text`)[destination]> is a
reversed one. Automatic correction is unavailable because the intended text and
destination require review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
