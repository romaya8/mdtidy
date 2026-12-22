package Markdown::Tidy::Rule::MD005;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD005',
        description           => 'Inconsistent indentation for list items at the same level',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['list-indent'],
        tags                  => ['bullet', 'ul', 'indentation'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $policy = $args{policy} // 'error';

    my $items = Markdown::Tidy::Util::List::scan_list_items($doc);
    my %expected_indent;
    my @diagnostics;

    for my $item (@$items) {
        my $key = "$item->{prefix}:$item->{level}:$item->{list_type}";
        if (!exists $expected_indent{$key}) {
            $expected_indent{$key} = $item->{indent_len};
            next;
        }

        my $expected = $expected_indent{$key};
        if ($item->{indent_len} != $expected) {
            push @diagnostics, {
                line       => $item->{line_no},
                column     => length($item->{prefix}) + 1,
                rule       => 'MD005',
                policy     => $policy,
                message    => sprintf('Inconsistent indentation for list items at the same level (expected %d, got %d).', $expected, $item->{indent_len}),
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
                message => 'Automatic repair is unavailable; inconsistent list indentation may indicate intended nesting or continuation structure.',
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

Markdown::Tidy::Rule::MD005 - Inconsistent indentation for list items at the same level

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD005->new;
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

This rule checks that list items at the same nesting level and within the same
list context (ordered or unordered) have identical indentation.

For example, all top-level bulleted items in a document should start at the
same column. Nested sublists at level 2 must consistently use the same
indentation across items at that level.

=head1 CHECK

Scan all list items using L<Markdown::Tidy::Util::List>. The first list item
observed for each C<(prefix, level, list_type)> context establishes the expected
indentation column. Any subsequent item with differing indentation triggers a
diagnostic reporting the expected and observed indentation widths.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, policy => $policy, params => $params)

Return diagnostics for list items whose indentation deviates from the
established indentation at that level.

=head2 tidy(document => $document, policy => $policy, params => $params)

Report violations with C<status=unavailable>. Because altering list item
indentation risks corrupting nested list hierarchies or continuation
blocks, automated fix is not performed.

=head1 CORRECTION LIMITS

Misalignment may indicate intended nesting or multi-line continuation.
Preserve the source content and report the diagnostics with an explanation
why automated repair is unavailable.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>, L<Markdown::Tidy::Util::List>

=cut
