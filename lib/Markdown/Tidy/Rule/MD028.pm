package Markdown::Tidy::Rule::MD028;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD028',
        description           => 'Blank line inside blockquote',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-blanks-blockquote'],
        tags                  => ['blockquote', 'whitespace'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    my @diagnostics;
    my $line_no = 0;
    my $in_blockquote = 0;
    my $blank_count = 0;
    my $last_blank_line = 0;

    for my $line (@$lines) {
        $line_no++;
        if ($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no)
            || $doc->is_literal_line($line_no)) {
            $in_blockquote = 0;
            $blank_count = 0;
            next;
        }

        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;
        if ($text =~ /\A {0,3}>/) {
            if ($in_blockquote && $blank_count > 0) {
                push @diagnostics, {
                    rule       => 'MD028',
                    line       => $last_blank_line,
                    column     => 1,
                    policy     => $self->default_policy,
                    message    => 'Blank line inside blockquote',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
            $in_blockquote = 1;
            $blank_count = 0;
        }
        elsif ($text =~ /\A\s*\z/) {
            if ($in_blockquote) {
                $blank_count++;
                $last_blank_line = $line_no;
            }
        }
        else {
            $in_blockquote = 0;
            $blank_count = 0;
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
                message => 'Automatic repair is unavailable; blank lines inside blockquotes require editorial review.',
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

Markdown::Tidy::Rule::MD028 - Blank line inside blockquote

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD028->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects runs of unmarked blank lines between adjacent blockquote lines
outside recognized fences and HTML blocks, including comments. One finding marks
the last blank line of each run. Automatic correction is unavailable because
joining or separating blockquotes requires editorial review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
