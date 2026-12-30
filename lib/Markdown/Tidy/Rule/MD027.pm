package Markdown::Tidy::Rule::MD027;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::List;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD027',
        description           => 'Multiple spaces after blockquote symbol',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-multiple-space-blockquote'],
        tags                  => ['blockquote', 'whitespace', 'indentation'],
        parameters            => {},
    };
}

# Find excess spaces after a blockquote marker. The quoted content is scanned
# as a nested document: the indentation of a line inside an open list item
# belongs to the list, however wide it is. Content indented by four or more
# columns is an indented code block or a paragraph continuation and is left
# alone.
sub _violations {
    my ($self, $doc) = @_;
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my ($offset, $prefix_seen) = (0, '');
    my (@items, @violations);
    for my $i (0 .. $#$lines) {
        my $line_no = $i + 1;
        my $start   = $offset;
        $offset += length $lines->[$i];
        (my $text = $lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;
        my ($prefix, $gap, $rest) = $text =~ /\A( {0,3}(?:>[ ]?)*>)([ \t]*)(.*)\z/;
        if (   !defined($prefix)
            || $doc->is_protected_line($line_no)
            || Markdown::Tidy::Util::Span::is_fenced_line($doc, $line_no)
            || $doc->is_literal_line($line_no))
        {
            ($prefix_seen, @items) = ('');
            next;
        }
        (my $chain = $prefix) =~ s/ //g;
        if ($chain ne $prefix_seen) {
            ($prefix_seen, @items) = ($chain);
        }
        next if $rest eq '';
        next if $gap =~ /\t/;
        my $cols = length($gap) > 0 ? length($gap) - 1 : 0;
        pop @items while @items && $cols < $items[-1];
        my $base = @items ? $items[-1] : 0;
        my $rel  = $cols - $base;
        if ($rel < 4 && $rest =~ /\A([*+-]|[0-9]{1,9}[.)])( +|\z)/
            && !Markdown::Tidy::Util::List::is_numeric_prose($doc, $line_no, "$1")) {
            my $marker_gap = length($2);
            $marker_gap = 1 if $marker_gap < 1 || $marker_gap > 4;
            push @items, $base + length($1) + $marker_gap;
        }
        # 4+ columns: indented code after a blank line, otherwise a paragraph
        # continuation whose text could start a block once the spaces go.
        next if $base || $rel <= 0 || $rel >= 4;
        push @violations, {
            line       => $line_no,
            column     => length($prefix =~ s/>.*//r) + 1,
            start_byte => $start + length($prefix),
            end_byte   => $start + length($prefix) + length($gap),
            keep       => ' ',
        };
    }
    return \@violations;
}

sub check {
    my ($self, %args) = @_;
    return [
        map {
            {   rule       => 'MD027',
                line       => $_->{line},
                column     => $_->{column},
                policy     => $self->default_policy,
                message    => 'Multiple spaces after blockquote symbol',
                correction => {status => 'not-requested', message => undef},
            }
        } @{$self->_violations($args{document})}
    ];
}

sub tidy {
    my ($self, %args) = @_;
    my $doc   = $args{document};
    my $delta = 0;
    for my $v (@{$self->_violations($doc)}) {
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD027',
            revision    => $doc->revision,
            start_byte  => $v->{start_byte} + $delta,
            end_byte    => $v->{end_byte} + $delta,
            replacement => $v->{keep},
            reason      => 'Multiple spaces after blockquote symbol',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += length($v->{keep}) - ($v->{end_byte} - $v->{start_byte});
    }
    return {
        diagnostics => [],
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD027 - Multiple spaces after blockquote symbol

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD027->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects excess spaces after the final blockquote symbol before nonblank content,
including nested blockquote prefixes. Recognized fenced-code lines are ignored.

The quoted content is read as a nested document after the marker and its one
optional space. The indentation of a line inside an open list item, such as a
nested item or continuation line below C<< > - a >>, belongs to the list and is
not reported, also when it is wider than the item's text column. Content
indented by four or more columns is an indented code block or a paragraph
continuation whose text could start a new block if the spaces were removed; it
is not reported. Lines whose whitespace contains a tab are not reported.

Under C<fix>, C<tidy> removes only the excess spaces, keeping one space, and
preserves the prefix and content.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
