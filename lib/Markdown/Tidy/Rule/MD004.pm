package Markdown::Tidy::Rule::MD004;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD004',
        description           => 'Unordered list style',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['ul-style'],
        tags                  => ['bullet', 'ul'],
        parameters            => {
            'style' => {
                type    => 'enum',
                default => 'consistent',
                values  => ['consistent', 'asterisk', 'plus', 'dash', 'sublist'],
            },
        },
    };
}

sub _scan_list_items {
    my ($self, $doc) = @_;
    my $all_items = Markdown::Tidy::Util::List::scan_list_items($doc);
    return [ grep { !$_->{is_ordered} } @$all_items ];
}

my %UNSAFE = (
    merge => 'Automatic repair is unavailable; the marker change separates this list '
        . 'from the adjacent one, and unifying it would merge both lists.',
    thematic_break =>
        'Automatic repair is unavailable; the new marker would turn this item into a thematic break.',
);

sub _violations {
    my ($self, $doc, $params) = @_;
    my $style = ($params // {})->{style} // 'consistent';
    my $items = $self->_scan_list_items($doc);
    return [] unless @$items;

    my $expected_fixed = {asterisk => '*', plus => '+', dash => '-'}->{$style};
    my $doc_style      = $style eq 'consistent' ? $items->[0]{marker} : undef;
    my $lines          = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my (%level_style, %last_at, @boundaries, @violations);

    for my $it (@$items) {
        my $expected =
              defined($expected_fixed) ? $expected_fixed
            : $style eq 'consistent'   ? $doc_style
            :                            ($level_style{$it->{level}} //= $it->{marker});

        # Consecutive same-marker items at one level form a run. A different
        # marker separates adjacent lists in CommonMark: after a blank line
        # the separation is intentional, on consecutive lines it is a typo.
        my $key      = "$it->{prefix}\0$it->{indent_len}";
        my $prev     = $last_at{$key};
        my $adjacent = $prev ? _adjacent($lines, $prev, $it) : undef;
        if ($adjacent && $prev->{marker} eq $it->{marker}) {
            $it->{run} = $prev->{run};
        }
        else {
            $it->{run} = {marker => $it->{marker}, target => $expected};
            push @boundaries, [$prev->{run}, $it->{run}] if ($adjacent // '') eq 'blank';
        }
        $last_at{$key} = $it;

        next unless defined($expected) && $it->{marker} ne $expected;
        # Match from the marker: indentation belongs to the enclosing item.
        (my $rewritten = $it->{raw_line}) =~ s/(?:\r\n|\r|\n)\z//;
        $rewritten = $expected . substr($rewritten, length($it->{prefix}) + $it->{indent_len} + 1);
        push @violations, {
            item           => $it,
            pos            => $it->{line_offset} + length($it->{prefix}) + $it->{indent_len},
            target         => $expected,
            thematic_break => scalar $rewritten =~ /\A(?:\Q$expected\E[ \t]*){3,}\z/,
        };
    }

    # The run after an intentional boundary keeps its marker. The run before
    # it keeps its marker too when correcting it would match the later run.
    for my $pair (@boundaries) {
        my ($before, $after) = @$pair;
        $after->{keep} = 1;
        $before->{keep} = 1 if $before->{target} eq $after->{marker};
    }
    for my $v (@violations) {
        $v->{unsafe} =
              $v->{item}{run}{keep} ? 'merge'
            : $v->{thematic_break}  ? 'thematic_break'
            :                         undef;
    }
    return \@violations;
}

# True when no line between two same-level items ends the earlier list: only
# blank lines, lines indented into the earlier item, or lazy continuations.
# Returns 'blank' when a blank line separates them, 'tight' otherwise.
sub _adjacent {
    my ($lines, $prev, $it) = @_;
    my $gap     = length($prev->{spaces_after});
    my $content = $prev->{indent_len} + $prev->{marker_len} + ($gap >= 1 && $gap <= 4 ? $gap : 1);
    my ($prev_blank, $saw_blank) = (0, 0);
    for my $n ($prev->{line_no} + 1 .. $it->{line_no} - 1) {
        (my $text = $lines->[$n - 1]) =~ s/(?:\r\n|\r|\n)\z//;
        if ($text =~ /\A[ \t>]*\z/) {$prev_blank = $saw_blank = 1; next}
        return 0 if index($text, $prev->{prefix}) != 0;
        my ($indent) = substr($text, length $prev->{prefix}) =~ /\A( *)/;
        return 0 if $prev_blank && length($indent) < $content;
        $prev_blank = 0;
    }
    return $saw_blank ? 'blank' : 'tight';
}

sub _diagnostic {
    my ($self, $v, $correction) = @_;
    my $it = $v->{item};
    return {
        rule       => 'MD004',
        line       => $it->{line_no},
        column     => length($it->{prefix}) + length($it->{indent}) + 1,
        policy     => $self->default_policy,
        message    => 'Unordered list style.',
        correction => $correction,
    };
}

sub check {
    my ($self, %args) = @_;
    return [map {$self->_diagnostic($_, {status => 'not-requested', message => undef})}
            @{$self->_violations($args{document}, $args{params})}];
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my @remaining;
    for my $v (@{$self->_violations($doc, $args{params})}) {
        if ($v->{unsafe}) {
            push @remaining,
                $self->_diagnostic($v, {status => 'unavailable', message => $UNSAFE{$v->{unsafe}}});
            next;
        }
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD004',
            revision    => $doc->revision,
            start_byte  => $v->{pos},
            end_byte    => $v->{pos} + 1,
            replacement => $v->{target},
            reason      => 'unordered list style',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
    }
    return {
        diagnostics => \@remaining,
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD004 - Unordered list style

=head1 SYNOPSIS

Called by the engine:

    my $rule = Markdown::Tidy::Rule::MD004->new;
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

Check unordered-list marker style. Under the default C<consistent> setting, all
unordered list items throughout the document must use the marker of the first
unordered list item found. Under explicit styles (C<asterisk>, C<plus>, or
C<dash>), items must use C<*>, C<+>, or C<-> respectively. Under C<sublist>,
markers must be consistent within each nesting level across lists, where the
first list item seen at each nesting level establishes the marker for that level.

=head1 RULE METADATA

Rule ID: C<MD004>.

Alias: C<ul-style>.

Tags: C<bullet>, C<ul>.

=head1 PARAMETERS

=over 4

=item style (C<consistent>, C<asterisk>, C<plus>, C<dash>, C<sublist>; default C<consistent>)

Configures the required unordered list marker style.

=back

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
Does not propose edits, mutate the document, or write output.

=head2 tidy(document => $document, params => $params)

Replaces nonconforming unordered-list markers with the expected character
through L<Markdown::Tidy::Edit> objects against the current revision. Returns
the findings it leaves unchanged with C<unavailable> correction status and a
C<continue> scheduler action.

=head1 CORRECTION LIMITS

Marker replacement preserves item indentation, nesting levels, continuation
lines, and surrounding content. A single marker byte is replaced by the target
marker byte.

In CommonMark a different marker starts a new list. When a blank line separates
an item from the previous same-level item and their markers differ, the
separation is treated as intentional: that item and the following items of its
run keep their marker, because unifying them would merge the two lists. The run
before the blank line also keeps its marker when correcting it would give it the
marker of the run after. A marker change between directly consecutive items is
treated as a typo and corrected. A replacement that would turn the item into a
thematic break, such as C<+ - - -> becoming C<- - - ->, is also left unchanged;
this is judged from the marker, so nested items are covered too. Both cases are reported
with C<unavailable> correction status.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
