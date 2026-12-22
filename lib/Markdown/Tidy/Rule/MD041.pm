package Markdown::Tidy::Rule::MD041;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD041',
        description           => 'First line in file should be a top level header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['first-line-h1'],
        tags                  => ['headers'],
        parameters            => {
            'level'              => {type => 'integer', default => 1, min => 1, max => 6},
            'front-matter-title' => {type => 'pattern', default => '^\\s*title\\s*[:=]'},
        },
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $expected_level = $params->{'level'} // $params->{level} // 1;
    my $pattern = $params->{'front-matter-title'} // $params->{front_matter_title} // '^\\s*title\\s*[:=]';

    if ($expected_level == 1 && defined($pattern) && length($pattern) && $pattern ne 'none') {
        my $regex = ref($pattern) eq 'Regexp' ? $pattern : qr/$pattern/m;
        my $fm = Markdown::Tidy::Util::Heading::extract_front_matter_title($doc, $regex);
        return [] if $fm;
    }

    # With front matter, the first non-blank body line takes the role of line 1.
    my $first_line = 1;
    if (my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($doc)) {
        my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
        my ($body) = grep {$raw_lines->[$_ - 1] !~ /\A\s*\z/} $fm_end + 1 .. @$raw_lines;
        $first_line = $body // 1;
    }
    if (@{$doc->protected_ranges}) {
        my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
        my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);
        my ($body) = grep {!$doc->is_protected_line($_)
            && $lines->[$_ - 1] !~ /\A\s*\z/} $fm_end + 1 .. @$lines;
        return [] unless defined $body;
        $first_line = $body;
    }

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    my $first = $headings->[0];
    if ($first && $first->{line} == $first_line && $first->{level} == $expected_level) {
        return [];
    }

    return [{
        rule       => 'MD041',
        line       => $first_line,
        column     => 1,
        policy     => $self->default_policy,
        message    => 'First line in file should be a top level header.',
        correction => {
            status  => 'not-requested',
            message => undef,
        },
    }];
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
                message => 'Automatic repair is unavailable; adding a top level header requires outline and title review.',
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

Markdown::Tidy::Rule::MD041 - First line in file should be a top level header

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD041->new;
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

Verify that the first line of the document is a heading at the configured level
(default 1). When the document starts with YAML front matter recognized by
L<Markdown::Tidy::Util::Heading/front_matter_end_line>, the first non-blank
line after the closing C<---> or C<...> takes the role of the first line.
Blank lines between the front matter and that line are allowed. Unterminated
front matter is ordinary content, so its opening C<---> is the first line.

When C<level> is 1 and C<front-matter-title> is configured and not C<none>,
check YAML front matter using
L<Markdown::Tidy::Util::Heading/extract_front_matter_title>. A matching
front-matter title satisfies the rule without a body heading.

When front-matter title detection is inactive or unmatched, inspect headings
with L<Markdown::Tidy::Util::Heading/find_headings>. The first heading must
occur on the first line and match C<level>. If that line is blank, contains
text other than a heading, or holds a heading at a different level, report a
violation there, at column 1. When front matter is followed by no content,
report the violation at line 1.

When protected regions are present, inspect the first unprotected nonblank
body line instead. An entirely protected body has no first-heading finding.
See L<Markdown::Tidy/PROTECTED REGIONS>.

=head1 RULE METADATA

Rule ID: C<MD041>.

Alias: C<first-line-h1>.

Tags: C<headers>.

=head1 PARAMETERS

=head2 level (integer; default 1, min 1, max 6)

Expected heading level for the initial document heading.

=head2 front-matter-title (pattern; default C<^\s*title\s*[:=]>)

Regular expression pattern to extract the document title from YAML front
matter. Set to C<none> to disable front-matter title detection.

=head1 METHODS

=head2 check(document => $document, params => $params)

Returns diagnostics for the first-line requirement without changing the
document or proposing edits.

=head2 tidy(document => $document, params => $params)

Report initial heading violations with an unavailable correction status.
Automatic repair is unavailable because inserting a top-level header requires
outline and title review.

=head1 CORRECTION LIMITS

Automatic repair is unsupported. Inserting a top-level heading requires choosing
a title and deciding document outline structure.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>, L<Markdown::Tidy::Util::Heading>

=cut
