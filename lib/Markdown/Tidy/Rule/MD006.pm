package Markdown::Tidy::Rule::MD006;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD006',
        description           => 'Consider starting bulleted lists at the beginning of the line',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['ul-start-left'],
        tags                  => ['bullet', 'ul', 'indentation'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $policy = $args{policy} // 'error';

    my $items = Markdown::Tidy::Util::List::scan_list_items($doc);
    my @diagnostics;

    for my $item (@$items) {
        if ($item->{is_list_start} && !$item->{is_ordered} && $item->{prefix} eq '' && $item->{indent_len} > 0) {
            push @diagnostics, {
                rule       => 'MD006',
                line       => $item->{line_no},
                column     => 1,
                policy     => $policy,
                message    => 'Consider starting bulleted lists at the beginning of the line.',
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
                message => 'Automatic repair is unavailable; outdenting top-level list items requires adjusting entire list hierarchy and continuation content.',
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

Markdown::Tidy::Rule::MD006 - Consider starting bulleted lists at the beginning of the line

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD006->new;
    my $check_result = $rule->check(
        document => $document,
        params   => $params,
    );

    my $tidy_result = $rule->tidy(
        document => $document,
        params   => $params,
    );

See L<Markdown::Tidy::Rules> for the result and policy contract.

=head1 DESCRIPTION

This rule checks that top-level unordered (bulleted) lists start at the
beginning of the line (with zero leading spaces).

=head1 CHECK

Scan list items using L<Markdown::Tidy::Util::List>. If the first item of a
top-level unordered list not inside a blockquote has leading indentation,
emit an MD006 diagnostic at column 1 of that line.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, policy => $policy, params => $params)

Return diagnostics for top-level bulleted lists that do not start at the
beginning of the line.

=head2 tidy(document => $document, policy => $policy, params => $params)

Report violations with C<status=unavailable>. Outdenting an entire list tree
and any associated multi-line continuation content cannot be performed safely
without manual review.

=head1 CORRECTION LIMITS

Outdenting top-level lists requires shifting subsequent items, nested sublists,
and continuation lines, which carries high risk of altering Markdown structure
or unintended list merging. The rule preserves the document source and reports the
violation with an explanation.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>, L<Markdown::Tidy::Util::List>

=cut
