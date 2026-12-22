package Markdown::Tidy::Rule::MD030;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD030',
        description           => 'Spaces after list markers',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['list-marker-space'],
        tags                  => ['ol', 'ul', 'whitespace'],
        parameters            => {
            'ul-single' => {type => 'integer', default => 1, min => 1},
            'ol-single' => {type => 'integer', default => 1, min => 1},
            'ul-multi'  => {type => 'integer', default => 1, min => 1},
            'ol-multi'  => {type => 'integer', default => 1, min => 1},
        },
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $policy = $args{policy} // 'error';
    my $params = $args{params} // {};

    my $items = Markdown::Tidy::Util::List::scan_list_items($doc);
    return [] unless @$items;

    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my %is_list_line = map { $_->{line_no} => 1 } @$items;

    my @all_lists;
    my @active_stack; # index = level
    my $prev_prefix = '';

    my sub close_lists_from {
        my ($from_level) = @_;
        while (@active_stack > $from_level) {
            my $list = pop @active_stack;
            push @all_lists, $list if $list && @{$list->{items}};
        }
    }

    for my $item (@$items) {
        if ($item->{prefix} ne $prev_prefix || $item->{is_list_start}) {
            close_lists_from(0);
            $prev_prefix = $item->{prefix};
        }

        my $level = $item->{level};

        if (@active_stack >= $level) {
            if ($item->{is_sublist_start} || ($active_stack[$level - 1] && $active_stack[$level - 1]{list_type} ne $item->{list_type})) {
                close_lists_from($level - 1);
            }
            else {
                close_lists_from($level);
            }
        }

        if ($level > 1 && @active_stack >= $level - 1 && $active_stack[$level - 2]) {
            $active_stack[$level - 2]{has_children} = 1;
        }

        if (!defined $active_stack[$level - 1]) {
            $active_stack[$level - 1] = {
                level              => $level,
                list_type          => $item->{list_type},
                items              => [],
                has_children       => 0,
                has_multiparagraph => 0,
            };
        }

        push @{$active_stack[$level - 1]{items}}, $item;
    }
    close_lists_from(0);

    # Detect multiparagraph items across all lists
    for my $list (@all_lists) {
        my $list_items = $list->{items};
        for my $it (@$list_items) {
            my $start_line = $it->{line_no};
            my $saw_blank = 0;
            for my $ln ($start_line + 1 .. scalar(@$raw_lines)) {
                last if $doc->is_protected_line($ln);
                my $line = $raw_lines->[$ln - 1] // '';
                last if $is_list_line{$ln};
                if ($line =~ /\A\s*\z/) {
                    $saw_blank = 1;
                }
                elsif ($saw_blank) {
                    my ($indent) = ($line =~ /\A([ ]*)\S/);
                    if (defined $indent && length($indent) > $it->{indent_len}) {
                        $list->{has_multiparagraph} = 1;
                    }
                    last;
                }
            }
            last if $list->{has_multiparagraph};
        }
    }

    my @diagnostics;
    for my $list (@all_lists) {
        my $is_multi = ($list->{has_children} || $list->{has_multiparagraph}) ? 1 : 0;
        my $srule = $is_multi ? 'multi' : 'single';
        my $p_name = "$list->{list_type}-$srule";
        my $p_alt  = "$list->{list_type}_$srule";
        my $expected = $params->{$p_name} // $params->{$p_alt} // 1;

        for my $item (@{$list->{items}}) {
            my $actual = length($item->{spaces_after});
            if ($actual != $expected) {
                my $col = length($item->{prefix}) + $item->{indent_len} + $item->{marker_len} + 1;
                push @diagnostics, {
                    rule       => 'MD030',
                    line       => $item->{line_no},
                    column     => $col,
                    policy     => $policy,
                    message    => "Spaces after list markers (expected $expected, got $actual)",
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }
    }

    @diagnostics = sort {
        $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column}
    } @diagnostics;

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
                message => 'Automatic repair is unavailable; adjusting marker spacing may alter list item content alignment and continuation indentation.',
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

Markdown::Tidy::Rule::MD030 - Spaces after list markers

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD030->new;
    my $diagnostics = $rule->check(
        document => $document,
        params   => { 'ul-single' => 1, 'ul-multi' => 1 },
    );

    my $result = $rule->tidy(
        document => $document,
        params   => { 'ul-single' => 1, 'ul-multi' => 1 },
    );

=head1 CHECK

Checks the number of spaces between a list marker and its content. Configurable
separately for ordered and unordered lists, as well as single-line and
multi-paragraph/child lists:

=over 4

=item * C<ul-single> (default: 1)

=item * C<ol-single> (default: 1)

=item * C<ul-multi> (default: 1)

=item * C<ol-multi> (default: 1)

=back

=head1 RULE METADATA

Rule ID: C<MD030>.

Alias: C<list-marker-space>.

Tags: C<ol>, C<ul>, C<whitespace>.

=head1 PARAMETERS

=over 4

=item ul-single, ol-single, ul-multi, ol-multi (positive integer; default 1)

Expected number of spaces after list markers for each category.

=back

=head1 METHODS

=head2 check(document => $document, params => $params)

Returns diagnostics for list items whose spacing after the marker does not match
the configured count.

=head2 tidy(document => $document, params => $params)

Returns diagnostics and reports C<status =E<gt> 'unavailable'> as modifying
marker spacing alters continuation indentation and child item alignment.

=cut
