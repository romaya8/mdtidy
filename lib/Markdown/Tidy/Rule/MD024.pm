package Markdown::Tidy::Rule::MD024;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD024',
        description           => 'Multiple headers with the same content',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-duplicate-header'],
        tags                  => ['headers'],
        parameters            => {'allow-different-nesting' => {type => 'boolean', default => 0}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $allow_diff_nesting = $params->{'allow-different-nesting'} // $params->{allow_different_nesting} // 0;

    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc);
    my @diagnostics;

    if ($allow_diff_nesting) {
        my @stack;
        my %seen;
        my $heading_idx = 0;

        for my $h (@$headings) {
            $heading_idx++;
            my $level = $h->{level};

            while (@stack && $stack[-1]{level} >= $level) {
                pop @stack;
            }

            my $parent_id = @stack ? $stack[-1]{id} : 'ROOT';
            my $key = "$parent_id\0$level";

            if ($seen{$key}{$h->{text}}) {
                push @diagnostics, {
                    rule       => 'MD024',
                    line       => $h->{line},
                    column     => $h->{column},
                    policy     => $self->default_policy,
                    message    => 'Multiple headers with the same content.',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
            else {
                $seen{$key}{$h->{text}} = 1;
            }

            push @stack, {
                id    => $heading_idx,
                level => $level,
                text  => $h->{text},
            };
        }
    }
    else {
        my %seen;
        for my $h (@$headings) {
            if ($seen{$h->{text}}++) {
                push @diagnostics, {
                    rule       => 'MD024',
                    line       => $h->{line},
                    column     => $h->{column},
                    policy     => $self->default_policy,
                    message    => 'Multiple headers with the same content.',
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
                message => 'Automatic repair is unavailable; renaming duplicate headings requires content and outline review.',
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

Markdown::Tidy::Rule::MD024 - Multiple headers with the same content

=head1 SYNOPSIS

Rule interface, called by the engine:

    my $rule = Markdown::Tidy::Rule::MD024->new;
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
L<Markdown::Tidy::Util::Heading/find_headings>. Compare heading text exactly,
retaining case, inline markup, escapes, and entities without normalization.

By default, any subsequent heading with the exact same text as an earlier
heading is a violation.

When C<allow-different-nesting> is true, compare only headings at the same
level under the same nearest lower-level parent heading occurrence. Headings
without a lower-level parent share the document root. Maintain an active
heading ancestry stack in document order; a heading closes active headings at
its own or deeper levels. Headings with identical text at different levels or
under different parent headings are allowed.

=head1 RULE METADATA

Rule ID: C<MD024>.

Alias: C<no-duplicate-header>.

Tags: C<headers>.

=head1 PARAMETERS

=head2 allow-different-nesting (boolean; default false)

Allow headings with identical content when placed under different parent
headings or across different heading levels.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for duplicate headings using the configured nesting option.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Report duplicate heading violations with an unavailable correction status.
Automatic repair is unavailable because renaming headings requires content and
outline review.

=head1 CORRECTION LIMITS

Renaming headings alters document structure, navigation anchors, and outline
semantics. Automatic repair is not supported.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>, L<Markdown::Tidy::Util::Heading>

=cut
