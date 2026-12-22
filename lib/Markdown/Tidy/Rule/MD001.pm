package Markdown::Tidy::Rule::MD001;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD001',
        description           => 'Header levels should only increment by one level at a time',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['header-increment'],
        tags                  => ['headers'],
        parameters            =>
            {'front-matter-title' => {type => 'pattern', default => '^\\s*title\\s*[:=]'}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $pattern = $params->{'front-matter-title'};

    my $old_level;
    if (defined($pattern) && length($pattern) && $pattern ne 'none') {
        my $regex = qr/$pattern/m;
        my $fm = Markdown::Tidy::Util::Heading::extract_front_matter_title($doc, $regex);
        $old_level = 1 if $fm;
    }

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    my @diagnostics;
    for my $h (@$headings) {
        if (defined($old_level) && $h->{level} > $old_level + 1) {
            push @diagnostics, {
                rule       => 'MD001',
                line       => $h->{line},
                column     => $h->{column},
                policy     => $self->default_policy,
                message    => 'Header levels should only increment by one level at a time.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
        $old_level = $h->{level};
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
                message => 'Automatic repair is unavailable; changing heading levels requires manual outline review.',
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

Markdown::Tidy::Rule::MD001 - Header levels should only increment by one level at a time

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD001->new;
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

Compare consecutive heading levels; an increase greater than one is a
violation. Decreases may skip levels. A recognized front-matter title can
supply the initial top level.

=head1 RULE METADATA

Rule ID: C<MD001>.

Alias: C<header-increment>.

Tags: C<headers>.

=head1 PARAMETERS

C<front-matter-title> (pattern; default C<^\s*title\s*[:=]>) matches
a line in YAML front matter to supply an initial level-one heading. Set it to
C<none> to disable title detection.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report violations with an unavailable correction explanation. Changing heading
levels automatically is not permitted because it requires human structural
review of the document outline.

=head1 CORRECTION LIMITS

Automatic correction is unavailable. Choosing heading levels requires
review of the outline and may change hierarchy or anchors.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
