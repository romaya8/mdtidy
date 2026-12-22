package Markdown::Tidy::Rule::MD025;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD025',
        description           => 'Multiple top level headers in the same document',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['single-h1'],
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
    my $expected_level = $params->{'level'} // $params->{level} // 1;
    my $pattern = $params->{'front-matter-title'} // $params->{front_matter_title} // '^\\s*title\\s*[:=]';

    my $has_fm_title = 0;
    if ($expected_level == 1 && defined($pattern) && length($pattern) && $pattern ne 'none') {
        my $regex = qr/$pattern/m;
        my $fm = Markdown::Tidy::Util::Heading::extract_front_matter_title($doc, $regex);
        $has_fm_title = 1 if $fm;
    }

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    my @diagnostics;
    my $seen_first = $has_fm_title ? 1 : 0;

    for my $h (@$headings) {
        next unless $h->{level} == $expected_level;

        if (!$seen_first) {
            $seen_first = 1;
            next;
        }

        push @diagnostics, {
            rule       => 'MD025',
            line       => $h->{line},
            column     => $h->{column},
            policy     => $self->default_policy,
            message    => 'Multiple top level headers in the same document.',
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
                message => 'Automatic repair is unavailable; demoting extra top level headers requires outline review.',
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

Markdown::Tidy::Rule::MD025 - Multiple top level headers in the same document

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD025->new;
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
L<Markdown::Tidy::Util::Heading/find_headings>. Identify headings matching the
configured C<level> (default 1).

When C<level> is 1 and C<front-matter-title> is configured and not C<none>,
check YAML front matter using
L<Markdown::Tidy::Util::Heading/extract_front_matter_title>. If the pattern
matches a front-matter key, the document title is in front matter, and all
matching headings in the markdown body are reported as violations.

When no front-matter title matches, the first heading at the configured level
serves as the document title. Each subsequent heading at that level is reported
as a violation.

=head1 RULE METADATA

Rule ID: C<MD025>.

Alias: C<single-h1>.

Tags: C<headers>.

=head1 PARAMETERS

=head2 level (integer; default 1, min 1, max 6)

Heading level considered the top-level document heading.

=head2 front-matter-title (pattern; default C<^\s*title\s*[:=]>)

Regular expression pattern to extract the document title from YAML front
matter. Set to C<none> to disable front-matter title detection.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for duplicate top-level headings using the configured level
and front-matter pattern. The document remains unchanged,
and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report top-level heading multiplicity violations with an unavailable correction
status. Automatic repair is unavailable because demoting extra top level headers
requires outline review.

=head1 CORRECTION LIMITS

Demoting top-level headings alters document structure, hierarchy, and outline
semantics. Automatic repair is not supported.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>, L<Markdown::Tidy::Util::Heading>

=cut
