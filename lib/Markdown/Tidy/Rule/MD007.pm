package Markdown::Tidy::Rule::MD007;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD007',
        description           => 'Unordered list indentation',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['ul-indent'],
        tags                  => ['bullet', 'ul', 'indentation'],
        parameters            => {'indent' => {type => 'integer', default => 3, min => 1}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $policy = $args{policy} // 'error';
    my $params = $args{params} // {};
    my $indent = $params->{indent} // 3;

    my $items = Markdown::Tidy::Util::List::scan_list_items($doc);
    my @diagnostics;

    for my $item (@$items) {
        next unless $item->{is_sublist_start};
        next unless $item->{list_type} eq 'ul';
        next unless defined $item->{parent_type} && $item->{parent_type} eq 'ul';

        my $expected_indent = $item->{parent_indent} + $indent;
        if ($item->{indent_len} != $expected_indent) {
            push @diagnostics, {
                rule       => 'MD007',
                line       => $item->{line_no},
                column     => length($item->{prefix}) + $item->{indent_len} + 1,
                policy     => $policy,
                message    => "Unordered list indentation (expected $expected_indent, got $item->{indent_len})",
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
                message => 'Automatic repair is unavailable; adjusting nested list indentation requires refactoring child items and continuation content.',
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

Markdown::Tidy::Rule::MD007 - Unordered list indentation

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD007->new;
    my $diagnostics = $rule->check(
        document => $document,
        params   => { indent => 3 },
    );

    my $result = $rule->tidy(
        document => $document,
        params   => { indent => 3 },
    );

=head1 CHECK

Checks unordered-list nesting indentation against the configured step
(default: 3 spaces). Only nested unordered lists under parent unordered lists
are compared, reporting diagnostics when a sublist does not match the parent's
indent plus the configured step.

=head1 RULE METADATA

Rule ID: C<MD007>.

Alias: C<ul-indent>.

Tags: C<bullet>, C<ul>, C<indentation>.

=head1 PARAMETERS

=over 4

=item indent (positive integer; default 3)

Configured number of spaces per indentation step for nested unordered lists.

=back

=head1 METHODS

=head2 check(document => $document, params => $params)

Returns diagnostics for unordered list items whose nesting indentation does
not match the configured step.

=head2 tidy(document => $document, params => $params)

Returns diagnostics and reports C<status =E<gt> 'unavailable'> as automatic
indentation adjustments for nested lists require review of continuation
lines and block elements.

=cut
