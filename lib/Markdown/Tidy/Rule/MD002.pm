package Markdown::Tidy::Rule::MD002;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD002',
        description           => 'First header should be a top level header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['first-header-h1'],
        tags                  => ['headers'],
        parameters            => {
            'level'              => {type => 'integer', default => 1, min => 1, max => 6},
            'front-matter-title' => {type => 'pattern', default => '^\\s*title\\s*[:=]'}
        },
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $expected_level = $params->{level} // 1;
    my $pattern = $params->{'front-matter-title'};

    # If front-matter title matches, it satisfies level 1 check
    if ($expected_level == 1 && defined($pattern) && length($pattern) && $pattern ne 'none') {
        my $regex = qr/$pattern/m;
        my $fm = Markdown::Tidy::Util::Heading::extract_front_matter_title($doc, $regex);
        return [] if $fm;
    }

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    return [] unless @$headings;

    my $first = $headings->[0];
    my @diagnostics;
    if ($first->{level} != $expected_level) {
        push @diagnostics, {
            rule       => 'MD002',
            line       => $first->{line},
            column     => $first->{column},
            policy     => $self->default_policy,
            message    => 'First header should be a top level header.',
            correction => {
                status  => 'not-requested',
                message => undef,
            },
        };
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
                message => 'Automatic repair is unavailable; outline review is required to choose the document title.',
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

Markdown::Tidy::Rule::MD002 - First header should be a top level header

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD002->new;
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

Check the level of the first heading, regardless of whether prose precedes
it. When the required level is 1, a recognized front-matter title satisfies the
rule. A document with no headings produces no finding; MD041 separately checks
the first physical line.

=head1 RULE METADATA

Rule ID: C<MD002>.

Alias: C<first-header-h1>.

Tags: C<headers>.

=head1 PARAMETERS

C<level> (integer from 1 through 6; default 1) sets the required first
heading level.

C<front-matter-title> (pattern; default C<^\s*title\s*[:=]>) recognizes a
front-matter title when C<level> is 1. Set it to C<none> to disable detection.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report violations with an unavailable correction explanation. Changing the
first heading level automatically is not permitted because it requires human
review of the document outline and title.

=head1 CORRECTION LIMITS

Automatic correction is unavailable. Choosing a title or changing the first
heading level requires review of the rest of the outline.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
