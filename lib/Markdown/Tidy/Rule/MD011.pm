package Markdown::Tidy::Rule::MD011;
use Moose;
use namespace::autoclean;
use Encode qw(decode encode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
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
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    my @diagnostics;
    my $line_no = 0;
    my $line_start_byte = 0;

    for my $line (@$lines) {
        $line_no++;
        my $line_len = length($line);

        if (($doc->is_protected_line($line_no) || Markdown::Tidy::Util::Span::is_fenced_line($doc, $line_no))) {
            $line_start_byte += $line_len;
            next;
        }

        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { decode('UTF-8', $raw, FB_CROAK) } // $raw;

        while ($str =~ /\([^)\n]+\)\[[^\]\^\n]+\]/g) {
            my $char_col = $-[0];
            my $match_prefix_bytes = length(encode('UTF-8', substr($str, 0, $char_col)));
            my $match_byte = $line_start_byte + $match_prefix_bytes;

            if (!Markdown::Tidy::Util::Span::is_in_code_span($doc, $match_byte)) {
                push @diagnostics, {
                    rule       => 'MD011',
                    line       => $line_no,
                    column     => $char_col + 1,
                    policy     => $self->default_policy,
                    message    => 'Reversed link syntax',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }

        $line_start_byte += $line_len;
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
C<(https://example.com)[example]>. Recognized fenced-code lines and matches
starting inside recognized code spans are ignored. Automatic correction is
unavailable because the intended text and destination require review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
