package Markdown::Tidy::Rule::MD026;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD026',
        description           => 'Trailing punctuation in header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-trailing-punctuation'],
        tags                  => ['headers'],
        parameters            => {'punctuation' => {type => 'string', default => '.,;:!?'}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $punctuation = exists $params->{punctuation} ? $params->{punctuation} : '.,;:!?';

    return [] unless defined($punctuation) && length($punctuation);

    my $re = qr/[\Q$punctuation\E]\z/;
    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    my @diagnostics;
    for my $h (@$headings) {
        my $text = $h->{text} // '';
        if ($text =~ $re && $text !~ /:[a-zA-Z0-9_+-]+:\z/) {
            push @diagnostics, {
                rule       => 'MD026',
                line       => $h->{line},
                column     => $h->{column},
                policy     => $self->default_policy,
                message    => 'Trailing punctuation in header.',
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
                message => 'Automatic repair is unavailable; removing trailing punctuation requires editorial review.',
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

Markdown::Tidy::Rule::MD026 - Trailing punctuation in header

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD026->new;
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

Find headings outside code fences and front matter using
L<Markdown::Tidy::Util::Heading/find_headings>. Inspect the text of each
heading for trailing characters matching the configured punctuation set.

Headings ending with an emoji shortcode (such as C<:smile:>) are not reported as
violations even if the punctuation set includes colons.

=head1 RULE METADATA

Rule ID: C<MD026>.

Alias: C<no-trailing-punctuation>.

Tags: C<headers>.

=head1 PARAMETERS

=head2 punctuation (string; default ".,;:!?")

A string containing individual punctuation characters to disallow at the end of
heading text. Each character is treated literally. An empty string disables the
rule.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for trailing punctuation in headings using the configured
punctuation characters. The document remains unchanged,
and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report trailing punctuation violations with an unavailable correction status.
Automatic repair is unavailable because removing punctuation requires editorial
review.

=head1 CORRECTION LIMITS

Automatic repair is unavailable because stripping trailing punctuation can alter
the tone, grammar, or intent of the heading text.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>, L<Markdown::Tidy::Util::Heading>

=cut
