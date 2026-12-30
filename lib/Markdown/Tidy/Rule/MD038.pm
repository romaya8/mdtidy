package Markdown::Tidy::Rule::MD038;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD038',
        description           => 'Spaces inside code span elements',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-space-in-code'],
        tags                  => ['whitespace', 'code'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $spans = Markdown::Tidy::Util::Span::find_code_spans($doc);
    my @diagnostics;

    for my $cs (@$spans) {
        my $raw = $cs->{raw};
        next if $doc->is_literal_line($cs->{line});
        # Exclude multiline code spans
        next if $raw =~ /\n/;

        my $opener_len = $cs->{opener_len};
        my $inner_bytes = substr($raw, $opener_len, length($raw) - 2 * $opener_len);
        my $inner = eval { decode('UTF-8', $inner_bytes, FB_CROAK) } // $inner_bytes;

        # Code that starts or ends with a backtick needs one space on each side;
        # CommonMark removes this pair, so only further spaces are wrong.
        my $has_spaces = $inner =~ /\A (?:`.*|.*`) \z/s
            ? $inner =~ /\A \s|\s \z/
            : $inner =~ /\A\s[^`]|[^`]\s\z/;

        if ($has_spaces) {
            push @diagnostics, {
                rule       => 'MD038',
                line       => $cs->{line},
                column     => $cs->{column},
                policy     => $self->default_policy,
                message    => 'Spaces inside code span elements',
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
                message => 'Automatic repair is unavailable; spaces inside code spans require editorial review.',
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

Markdown::Tidy::Rule::MD038 - Spaces inside code span elements

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD038->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects leading or trailing whitespace inside a recognized code span when
the adjacent inner character is not a backtick. Code that starts or ends with a
backtick needs a space on both sides, as in C<`` $` ``>; this pair is accepted,
further spaces are reported. Spans containing LF are skipped, as are indented
code and HTML blocks.
Automatic correction is unavailable because whitespace may be code content.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
