package Markdown::Tidy::Rule::MD003;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD003',
        description           => 'Header style',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['header-style'],
        tags                  => ['headers'],
        parameters            => {
            'style' => {
                type    => 'enum',
                default => 'consistent',
                values  => ['consistent', 'atx', 'atx-closed', 'setext', 'setext-with-atx']
            }
        },
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $style = $params->{style} // 'consistent';

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    return [] unless @$headings;

    my $target_style = $style;
    if ($target_style eq 'consistent') {
        my $first_style = $headings->[0]{style};
        $first_style = 'atx-closed' if $first_style eq 'atx_closed';
        $target_style = $first_style;
    }

    my @diagnostics;
    for my $h (@$headings) {
        my $h_style = $h->{style};
        $h_style = 'atx-closed' if $h_style eq 'atx_closed';

        my $valid = 0;
        if ($target_style eq 'setext-with-atx') {
            if ($h_style eq 'setext') {
                $valid = 1;
            }
            elsif ($h_style eq 'atx' && $h->{level} > 2) {
                $valid = 1;
            }
        }
        else {
            $valid = ($h_style eq $target_style) ? 1 : 0;
        }

        unless ($valid) {
            push @diagnostics, {
                rule       => 'MD003',
                line       => $h->{line},
                column     => $h->{column},
                policy     => $self->default_policy,
                message    => 'Header style.',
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
                message => 'Automatic repair is unavailable; header style conversion requires manual review.',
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

Markdown::Tidy::Rule::MD003 - Header style

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD003->new;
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

Check ATX, closed ATX, and Setext styles against the requested style. The
mixed C<setext-with-atx> style permits ATX at levels three and deeper.

=head1 RULE METADATA

Rule ID: C<MD003>.

Alias: C<header-style>.

Tags: C<headers>.

=head1 PARAMETERS

C<style> accepts C<consistent>, C<atx>, C<atx-closed>, C<setext>, or
C<setext-with-atx>. The default, C<consistent>, uses the first heading's style.
C<setext-with-atx> requires Setext for levels one and two and open ATX for
deeper levels.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report violations with an unavailable correction explanation. Automatic
conversion between heading styles is not permitted because Setext cannot
represent levels 3-6 and style changes require manual outline review.

=head1 CORRECTION LIMITS

Automatic conversion between heading styles is unavailable. Setext cannot
represent levels three through six, and style changes require outline review.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
