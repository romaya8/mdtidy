package Markdown::Tidy::Rule::MD018;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD018',
        description           => 'No space after hash on atx style header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-missing-space-atx'],
        tags                  => ['headers', 'atx', 'spaces'],
        parameters            => {},
    };
}

my $AMBIGUOUS =
    'Automatic repair is unavailable; "#text" after a blank line, heading, list item, '
    . 'or fence may be a tag rather than a heading.';

# Two or more hashes ("##text") are never a tag: always a fixable heading.
# A single "#text" is a heading only on the first content line. After ordinary
# text it continues that paragraph and is not reported. After a blank line,
# heading, list item, or fence its intent is ambiguous: report without fixing.
sub _candidates {
    my ($self, $doc) = @_;
    my $lines  = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);
    my ($offset, $prev_kind, @found) = (0, 'start');
    for my $i (0 .. $#$lines) {
        my $line_no = $i + 1;
        my $start   = $offset;
        $offset += length $lines->[$i];
        next if $line_no <= $fm_end;
        (my $text = $lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;
        my $kind =
              $doc->is_fenced_line($line_no)                  ? 'structure'
            # Leading blank lines keep the first-content-line state.
            : $text =~ /\A[ \t]*\z/ ? ($prev_kind eq 'start' ? 'start' : 'structure')
            : $text =~ /\A {0,3}#{1,6}(?:[ \t]|\z)/           ? 'structure'
            : $text =~ /\A {0,3}(?:=+|-+)[ \t]*\z/            ? 'structure'
            : $text =~ /\A[ \t]*(?:[*+-]|[0-9]{1,9}[.)])(?:[ \t]|\z)/ ? 'structure'
            :                                                   'text';
        if (   !$doc->is_protected_line($line_no)
            && !$doc->is_fenced_line($line_no)
            && !$doc->is_literal_line($line_no)
            && $text =~ /\A( {0,3})(#{1,6})(?!#)[^ \t#]/)
        {
            my ($indent, $hashes) = ($1, $2);
            my $single = length($hashes) == 1;
            if (!$single || $prev_kind ne 'text') {
                push @found, {
                    line    => $line_no,
                    column  => length($indent) + 1,
                    insert  => $start + length($indent) + length($hashes),
                    fixable => !$single || $prev_kind eq 'start',
                };
                $kind = 'structure';
            }
        }
        $prev_kind = $kind;
    }
    return \@found;
}

sub _diagnostic {
    my ($self, $candidate, $correction) = @_;
    return {
        rule       => 'MD018',
        line       => $candidate->{line},
        column     => $candidate->{column},
        policy     => $self->default_policy,
        message    => 'No space after hash on atx style header.',
        correction => $correction,
    };
}

sub check {
    my ($self, %args) = @_;
    return [map {$self->_diagnostic($_, {status => 'not-requested', message => undef})}
            @{$self->_candidates($args{document})}];
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my (@remaining, $delta);
    $delta = 0;
    for my $candidate (@{$self->_candidates($doc)}) {
        if (!$candidate->{fixable}) {
            push @remaining,
                $self->_diagnostic($candidate, {status => 'unavailable', message => $AMBIGUOUS});
            next;
        }
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD018',
            revision    => $doc->revision,
            start_byte  => $candidate->{insert} + $delta,
            end_byte    => $candidate->{insert} + $delta,
            replacement => ' ',
            reason      => 'no space after hash on atx style header',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += 1;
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

Markdown::Tidy::Rule::MD018 - No space after hash on atx style header

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD018->new;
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

Report ATX headings that lack whitespace after their opening hash sequence.
Only lines with zero to three leading spaces and one to six hash characters
immediately followed by non-whitespace content are checked. Lines inside
fenced code blocks and HTML blocks are ignored.

Two or more hashes (C<##text>) are always treated as a heading. A single hash
may also start a tag such as C<#hashtag>, so its position decides intent: on the
first content line (after any front matter and blank lines) it is a heading; after a line of
ordinary text it continues that paragraph and is not reported; after a blank
line, a heading, a list item, or a fence it is reported as ambiguous.

=head1 RULE METADATA

Rule ID: C<MD018>.

Alias: C<no-missing-space-atx>.

Tags: C<headers>, C<atx>, C<spaces>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Inserts a single space between the opening hash sequence and heading
content for each violation that is a heading. Corrections use
L<Markdown::Tidy::Edit> objects against the current revision. Ambiguous
single-hash findings remain unchanged and are returned with C<unavailable>
correction status, followed by a C<continue> scheduler action.

=head1 CORRECTION LIMITS

Add spacing only after opening hashes of ATX headings outside code blocks. Lines
with four or more leading spaces or more than six hash characters are not ATX
headings and remain untouched.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
