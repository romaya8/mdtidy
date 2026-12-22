package Markdown::Tidy::Rule::MD301;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD301',
        description           => 'Missing closing fence',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my @diagnostics;

    for my $f (@{$doc->fences}) {
        if (!defined $f->{closer_span}) {
            push @diagnostics, {
                rule       => 'MD301',
                line       => $f->{opener_line},
                column     => 1,
                policy     => $self->default_policy,
                message    => 'Missing closing fence',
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
    my $doc = $args{document};
    my $diagnostics = $self->check(%args);
    my $action = 'continue';

    for my $f (@{$doc->fences}) {
        if (!defined $f->{closer_span}) {
            if ($f->{closing_insertion}) {
                my $ins = $f->{closing_insertion};
                my $replacement =
                    ($ins->{needs_leading_terminator} ? $ins->{terminator_bytes} : '')
                  . $ins->{prefix_bytes}
                  . ($f->{marker} x $f->{minimum_closing_length})
                  . $ins->{terminator_bytes};

                my $edit = Markdown::Tidy::Edit->new(
                    rule_id     => 'MD301',
                    revision    => $doc->revision,
                    start_byte  => $ins->{byte_offset},
                    end_byte    => $ins->{byte_offset},
                    replacement => $replacement,
                    reason      => 'Missing closing fence',
                );
                next unless $doc->can_edit($edit);
                $doc->apply_edit($edit);
                $action = 'rerun-self';
                last;
            }
            elsif ($f->{unavailable_reason}) {
                for my $d (@$diagnostics) {
                    $d->{correction} = {
                        status  => 'unavailable',
                        message => $f->{unavailable_reason},
                    };
                }
            }
        }
    }

    return {
        diagnostics => $diagnostics,
        action      => $action,
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD301 - Missing closing fence

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD301->new;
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

Report the opening line of each recognized fenced code block that closes
implicitly at the end of its containing block or at document EOF. An absent
closing marker is an analyzable rule violation, not a fatal Base preflight
error. Blank lines and heading-like code do not establish an earlier
closing boundary.

=head1 POLICY AND PARAMETERS

The canonical rule ID is C<MD301>. The default policy is C<fix>. The rule
accepts C<off>, C<warn>, C<error>, and C<fix>; it has no rule-specific
parameters. C<check> reports without editing, including at the default
policy. Only C<tidy> may apply a correction, and writing a destination
requires an explicit output request. See L<Markdown::Tidy::Config>.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for implicit fence closures without edits or source
mutation.

=head2 tidy(document => $document, params => $params)

Inserts one closing fence through a L<Markdown::Tidy::Edit> against the current
revision and returns C<rerun-self> so the engine reanalyzes the document before
continuing. A prior C<check> call is unnecessary; the engine calls this method
only under C<fix>.

At top level, the closer is inserted at EOF. Inside a list or blockquote, it
is inserted at the containing block's recorded end with the required prefix.
The marker matches the opener and uses its minimum closing length. Existing
content is preserved. Inserted lines use the immediately preceding line's
terminator, or LF when the source has none. MD047 may later normalize
terminators to LF under its own policy.

When the fence descriptor supplies no safe insertion and records an unavailable
reason, the source remains unchanged and findings receive that explanation.
With no insertion, the scheduler action is C<continue>.

=head1 SEE ALSO

L<Markdown::Tidy::Rule>, L<Markdown::Tidy::Rules>,
L<Markdown::Tidy::Config>, L<Markdown::Tidy::Document>

=cut
