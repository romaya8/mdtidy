package Markdown::Tidy::Rule::MD039;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD039',
        description           => 'Spaces inside link text',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-space-in-links'],
        tags                  => ['whitespace', 'links'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Span::masked_prose_lines($doc, 'X');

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

        while ($str =~ /\[((?:[^\[\]\\]|\\.)*)\]\(([^\)\\]*)\)/g) {
            my $inner = $1;
            my $col = $-[0] + 1;

            if ($inner =~ /\A\s/ || $inner =~ /\s\z/) {
                push @diagnostics, {
                    rule       => 'MD039',
                    line       => $line_no,
                    column     => $col,
                    policy     => $self->default_policy,
                    message    => 'Spaces inside link text',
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
    my $diagnostics = $self->check(%args);
    my @tidy_diagnostics;
    for my $d (@$diagnostics) {
        push @tidy_diagnostics, {
            %$d,
            correction => {
                status  => 'unavailable',
                message => 'Automatic repair is unavailable; spaces inside link text require editorial review.',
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

Markdown::Tidy::Rule::MD039 - Spaces inside link text

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD039->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects leading or trailing whitespace inside the text brackets of inline
Markdown links. Initial YAML front matter, recognized
fences, indented code, and HTML blocks are excluded.
The check masks recognized inline code spans across all the lines they
cover, along with opaque constructs such as inline HTML tags and link
destinations. It checks the brackets and text of inline links. Automatic
correction is unavailable because link text requires editorial review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
