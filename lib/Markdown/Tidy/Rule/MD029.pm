package Markdown::Tidy::Rule::MD029;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::List;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Span;
use Markdown::Tidy::Edit;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD029',
        description           => 'Ordered list item prefix',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['ol-prefix'],
        tags                  => ['ol'],
        parameters => {'style' => {type => 'enum', default => 'one', values => ['one', 'ordered']}},
    };
}

sub _violations {
    my ($self, $paragraph_lines, %args) = @_;
    my $doc    = $args{document};
    my $policy = $args{policy} // $self->default_policy;
    my $params = $args{params} // {};
    my $style  = $params->{style} // 'one';

    my $items = Markdown::Tidy::Util::List::scan_list_items($doc, $paragraph_lines);
    my @diagnostics;
    my %level_counters;
    my $prev_level = 0;
    my $prev_prefix = '';

    for my $item (@$items) {
        if ($item->{prefix} ne $prev_prefix) {
            %level_counters = ();
            $prev_prefix = $item->{prefix};
            $prev_level = 0;
        }

        if ($item->{is_list_start}) {
            %level_counters = ();
        }

        my $level = $item->{level};
        if ($level < $prev_level) {
            for my $l (keys %level_counters) {
                delete $level_counters{$l} if $l > $level;
            }
        }
        if ($item->{is_sublist_start}) {
            delete $level_counters{$level};
        }
        $prev_level = $level;

        next unless $item->{is_ordered};

        $level_counters{$level} = ($level_counters{$level} // 0) + 1;
        my $expected_num = ($style eq 'ordered') ? $level_counters{$level} : 1;

        if ($item->{marker} =~ /\A(\d+)([.)])\z/) {
            my ($got_num, $delim) = ($1, $2);
            if ($got_num != $expected_num) {
                push @diagnostics, {
                    item         => $item,
                    expected_num => $expected_num,
                    diagnostic   => {
                        rule       => 'MD029',
                        line       => $item->{line_no},
                        column     => length($item->{prefix}) + $item->{indent_len} + 1,
                        policy     => $policy,
                        message    => "Ordered list item prefix (expected ${expected_num}${delim}, got ${got_num}${delim})",
                        correction => {
                            status  => 'not-requested',
                            message => undef,
                        },
                    },
                };
            }
        }
    }

    return \@diagnostics;
}

sub check {
    my ($self, %args) = @_;
    my (undef, $paragraph_lines) = _scan_context($args{document});
    return [map {$_->{diagnostic}} @{$self->_violations($paragraph_lines, %args)}];
}

my $THEMATIC_BREAK = qr/\A(?:(?:\* *){3,}|(?:- *){3,}|(?:_ *){3,})\z/;
# Column-0 ordered item: number, delimiter, padding, content.
my $ORDERED_ITEM = qr/\A([0-9]{1,9})([.)])( {1,4})(\S.*)\z/;

sub _plain_text {
    my ($text, $in_paragraph) = @_;
    return 0 if $text eq '' || $text =~ /[\t\\]/;
    return 0 if !$in_paragraph && $text =~ /\A\[/;
    return 0 if $text =~ /\A(?: |>|\#{1,6}(?: |\z)|[-+*](?: |\z)|[0-9]+[.)](?: |\z)|`{3}|~{3})/;
    return 0 if $text =~ /\A(?:=+|-+) *\z/ || $text =~ $THEMATIC_BREAK;
    return 1;
}

sub _scan_context {
    my ($doc) = @_;
    my (%verified, %paragraph_lines, @run);
    my ($state, $blank, $line_no, $offset) = ('ROOT', 0, 0, 0);
    my $verify_edits = 1;
    my ($bullet_marker, $bullet_indent);
    my ($code_spans, $span_index);
    my $link_opener;
    my $remember_link_opener = sub {
        my ($text, $text_offset) = @_;
        # Backticks in destinations, titles, and reference labels may look
        # like code openers to the shared span scanner.
        if (!defined($link_opener) && $text =~ /\](?:\(|\[)/) {
            $link_opener = $text_offset + $-[0];
        }
    };
    my $plain_prose = sub {
        my ($text, $text_offset, $continues, $in_paragraph) = @_;
        return 0 unless _plain_text($text, $in_paragraph // $continues);
        undef $link_opener unless $continues;
        $remember_link_opener->($text, $text_offset);
        while ($text =~ /</g) {
            my $angle = $text_offset + $-[0];
            $code_spans //= Markdown::Tidy::Util::Span::find_code_spans($doc);
            $span_index //= 0;
            # Both the lines and their code spans are in source order.
            ++$span_index while $span_index < @$code_spans && $code_spans->[$span_index]{end_byte} <= $angle;
            my $span = $code_spans->[$span_index];
            return 0 unless $span && $span->{start_byte} >= $text_offset && $span->{start_byte} <= $angle
                && $span->{end_byte} <= $text_offset + length($text);
            return 0 if defined($link_opener) && $span->{start_byte} >= $link_opener;
        }
        return 1;
    };
    my $finish = sub {
        if ($verify_edits) {
            for my $i (0 .. $#run) {
                $verified{$run[$i]{line}} = {
                    index => $i + 1, first => $i == 0, start => $run[0]{number},
                };
            }
        }
        @run = ();
    };
    for my $line (@{Markdown::Tidy::Util::Bytes::lines($doc->bytes)}) {
        ++$line_no;
        my $line_offset = $offset;
        $offset += length($line);
        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;
        if ($doc->is_protected_byte($line_offset) || $doc->is_fenced_byte($line_offset)) {
            $state = 'STOP';
            last;
        }
        if ($text =~ /\A *\z/) {
            if ($state eq 'RUN' || $state eq 'BULLET') {$blank = 1}
            else {$state = 'ROOT'}
            next;
        }
        if ($text =~ /\A\#{1,6} +/) {
            $finish->() if $state eq 'RUN';
            $state = 'ROOT';
            next;
        }
        if ($state eq 'PARAGRAPH' || (!$blank && ($state eq 'BULLET' || $state eq 'RUN'))) {
            my $indent = $state eq 'BULLET' ? $bullet_indent
                       : $state eq 'RUN'    ? $run[-1]{indent}
                       :                      0;
            # Inside an item, up to three extra spaces can precede a marker.
            my $max_indent = $indent ? $indent + 3 : 0;
            if ($text !~ /[\t<\\]/
                && $text =~ /\A( {$indent,$max_indent})([0-9]{1,9})[.)] {1,4}\S/
                && 0 + $2 != 1) {
                $paragraph_lines{$line_no} = 1;
                if (length($1) != $indent) {
                    if ($state ne 'BULLET') {
                        $state = 'STOP';
                        last;
                    }
                    # Keep scanning for prose without verifying later edits.
                    $verify_edits = 0;
                }
                $remember_link_opener->($text, $line_offset);
                next;
            }
        }
        # A column-0 bullet after a blank line cannot be a child of the run's
        # last item, so it starts a new list.
        if (($state ne 'RUN' || $blank) && $text =~ /\A([-+*])( {1,4})(\S.*)\z/) {
            my ($marker, $padding, $content) = ($1, $2, $3);
            my $indent = 1 + length($padding);
            if (($state eq 'BULLET' && $marker ne $bullet_marker)
                || $text =~ $THEMATIC_BREAK || !$plain_prose->($content, $line_offset + $indent, 0)) {
                $state = 'STOP';
                last;
            }
            $finish->() if $state eq 'RUN';
            ($state, $blank) = ('BULLET', 0);
            ($bullet_marker, $bullet_indent) = ($marker, $indent);
            next;
        }
        # Likewise, a column-0 ordered item after a blank line starts a new
        # list; the ordered-item branch below handles it.
        if ($state eq 'BULLET' && !($blank && $text =~ $ORDERED_ITEM)) {
            # Plain prose up to three columns past the content column stays in
            # the item: four would start indented code after a blank line.
            # MD013 of 0.001 wrapped one column past the text of a "- " item.
            my ($extra, $content) = $text =~ /\A {$bullet_indent}( {0,3})(\S.*)\z/;
            if (defined($content)
                && $plain_prose->($content, $line_offset + $bullet_indent + length($extra), !$blank, 0)) {
                $blank = 0;
                next;
            }
            if ($blank && $plain_prose->($text, $line_offset, 0)) {
                $state = 'PARAGRAPH';
                next;
            }
            $state = 'STOP';
            last;
        }
        if ($text =~ $ORDERED_ITEM) {
            my ($number, $delimiter, $padding, $content) = ($1, $2, $3, $4);
            my $indent = length($number) + 1 + length($padding);
            unless ($plain_prose->($content, $line_offset + $indent, 0)) {$state = 'STOP'; last}
            $finish->() if $state eq 'RUN' && $delimiter ne $run[-1]{delimiter};
            push @run, {
                line => $line_no, number => 0 + $number, delimiter => $delimiter,
                indent => $indent,
            };
            ($state, $blank) = ('RUN', 0);
            next;
        }
        if ($state eq 'RUN') {
            my $indent = $run[-1]{indent};
            if ($text =~ /\A {$indent}(\S.*)\z/ && $plain_prose->($1, $line_offset + $indent, !$blank)) {
                $blank = 0;
                next;
            }
            if ($blank && $plain_prose->($text, $line_offset, 0)) {
                $finish->();
                $state = 'PARAGRAPH';
                next;
            }
            $state = 'STOP';
            last;
        }
        unless ($plain_prose->($text, $line_offset, $state eq 'PARAGRAPH')) {$state = 'STOP'; last}
        $state = 'PARAGRAPH';
    }
    # Publish a run only after its end is proven; an unsupported later child
    # invalidates all of its pending candidates. STOP never resumes.
    $finish->() if $state eq 'RUN';
    return (\%verified, \%paragraph_lines);
}

sub _correction_plan {
    my ($self, %args) = @_;
    my ($verified, $paragraph_lines) = _scan_context($args{document});
    my $style = ($args{params} // {})->{style} // 'one';
    my $violations = $self->_violations($paragraph_lines, %args);
    for my $v (@$violations) {
        my $it = $v->{item};
        my $context = $verified->{$it->{line_no}};
        $v->{reason} =
              !$context ? 'List context is outside the supported plain flat-list prefix.'
            : $context->{first} ? 'The first list marker controls rendered numbering and is preserved.'
            : $context->{start} != 1 ? 'This list starts at a number other than 1, so all its markers are preserved.'
            : $v->{expected_num} != ($style eq 'ordered' ? $context->{index} : 1)
                ? 'The expected number does not agree with the verified list run.'
            : length("$v->{expected_num}") != $it->{marker_len} - 1
                ? 'Changing the number of digits may alter continuation indentation.'
            : undef;
    }
    return $violations;
}

sub assess {
    my ($self, %args) = @_;
    return {diagnostics => [map {
        my $v = $_;
        +{%{$v->{diagnostic}}, defined($v->{reason}) ? (
            correction => {status => 'unavailable', message => $v->{reason}}
        ) : ()}
    } @{$self->_correction_plan(%args)}]};
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};
    for my $v (reverse @{$self->_correction_plan(%args)}) {
        next if defined $v->{reason};
        my $it = $v->{item};
        my $edit = Markdown::Tidy::Edit->new(
            rule_id => 'MD029', revision => $doc->revision,
            start_byte => $it->{marker_offset},
            end_byte => $it->{marker_offset} + $it->{marker_len} - 1,
            replacement => "$v->{expected_num}",
            reason => 'ordered list prefix',
        );
        $doc->apply_edit($edit) if $doc->can_edit($edit);
    }
    return {diagnostics => $self->assess(%args)->{diagnostics}, action => 'continue'};
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD029 - Ordered list item prefix

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD029->new;
    my $diagnostics = $rule->check(
        document => $document,
        params   => { style => 'one' },
    );

    my $result = $rule->tidy(
        document => $document,
        params   => { style => 'one' },
    );

=head1 CHECK

Checks ordered list item prefixes against the configured numbering style:

=over 4

=item * C<one>: every ordered list item must use prefix C<1.> (or C<1)>).

=item * C<ordered>: ordered list items within each list must be sequentially numbered (1, 2, 3...).

=back

The default policy is C<fix>. Checking remains read-only; tidying attempts the
supported corrections below. Explicit C<error> or C<warn> policies report
without changing prefixes.

In the supported document prefix, a marker with numeric value other than 1
continues an open paragraph when it would otherwise start a new ordered list.
This applies to C<.> and C<)> in column-zero root prose and in plain flat list
items. MD029 excludes these lines from list numbering. Recognition can
continue past an extra-indented numeric continuation in a plain bullet item
and into a blank-separated root paragraph. A same-level sibling or a child
list starting after a blank line can still use another number. After the
scanner stops at unsupported syntax, lexical diagnostics may still report
number-like prose.

=head1 RULE METADATA

Rule ID: C<MD029>.

Alias: C<ol-prefix>.

Tags: C<ol>.

=head1 PARAMETERS

=over 4

=item style (enum: C<one>, C<ordered>; default C<one>)

Required prefix numbering style for ordered lists.

=back

=head1 METHODS

=head2 check(document => $document, params => $params)

Returns diagnostics for ordered list items whose numbering does not match the
configured style.

=head2 tidy(document => $document, params => $params)

Replace eligible later-item digits with the expected number through
L<Markdown::Tidy::Edit>, then return current diagnostics and a C<continue>
action. Delimiters, padding, content, and line endings remain unchanged.

=head2 assess(document => $document, params => $params)

Return original-snapshot diagnostics with unavailable reasons for unsupported
corrections, without editing. Report-only CLI assessment uses the same
correction plan as tidying, even when safe and unavailable findings coexist.

=head1 CORRECTION LIMITS

MD029 corrects equal-width digit changes in verified later items of plain,
flat, column-zero ordered lists that start at numeric value 1. Both C<one>
and C<ordered> styles and both delimiters are supported. The first marker
controls the rendered start number and is always preserved. When a run
starts at a different number, MD029 reports numbering violations and keeps
all of that run's markers. A delimiter change begins a new run. A change
such as C<10.> to C<1.>, or C<1.> to C<10.>, is unavailable because it would
move the content column. Already-accepted leading-zero spellings are preserved.

Verification scans from document start through a supported prefix containing
ordinary column-zero prose, spaced ATX headings, blank lines, and supported
flat lists. Root prose, flat list-item text, and aligned list continuations may
contain less-than signs inside recognized inline code spans that open and close
on the same line. Each span must start before any potential link delimiter
(C<](> or C<][>) in the same paragraph, including on preceding lines. This
preserves the cutoff when a backtick may be part of a link destination, title,
or reference label.
A line beginning with C<[> can continue established root prose or an
uninterrupted ordered-item paragraph at its exact content column. Verification
stops at a bracket-leading block start, which can be a link reference definition.

Ordered items require 1–9 ASCII digits, a dot or closing parenthesis, 1–4
ASCII spaces, and nonempty plain text. Only an ordered marker with numeric
value 1 can interrupt a paragraph. A supported bullet block uses a single
marker type (C<->, C<+>, or C<*>) at column zero, with 1–4 ASCII spaces and
nonempty plain text per item. In an ordered item, continuation prose must
start exactly at the item's content column for verification to continue. In a
bullet item, plain prose may start up to three spaces past the content column,
before or after a blank line. This accepts the width MD013 of 0.001 used to wrap a
C<- > item with the default C<MD007-indent> of 3. A nested list marker at that
indentation still stops verification.

The checker can recognize a numeric continuation without less-than signs and
with up to three extra spaces inside a supported list item. Such extra
indentation ends edit verification for the rest of the document. In a plain
bullet item it also allows diagnostic scanning to continue. Blank lines may
separate items or aligned paragraphs. Scanning continues past a supported
bullet block at a spaced column-zero ATX heading, at plain column-zero prose
following a blank line, or at a column-zero ordered item following a blank
line. A column-zero bullet item following a blank line likewise ends an
ordered run and starts a bullet block. A column-zero marker cannot be a child
of the preceding item, so either transition starts a new list. Without a
separating blank line, a transition between ordered and bullet items stops
verification.

Unsupported syntax stops verification for the entire remaining suffix.
Examples include front matter, fences, protected regions, HTML/comments,
blockquotes, nested lists, transitions between ordered and unordered lists
without a separating blank line, a marker change between consecutive
bullet blocks, empty items, thematic breaks, Setext underlines, lazy
continuations, and extra indentation other than bullet prose as described
above. Plain-text recognition rejects tabs, backslashes, and block-leading
syntax. The bracket exception applies only within the established paragraphs
described above. A list after a closed fence or HTML block can remain
unavailable even when a full parser could prove it safe.

Buffer each run until its end is established by a heading, a new delimiter,
unindented prose or a column-zero bullet item after a blank line, or EOF.
Unsupported child syntax invalidates the entire pending run, including earlier
otherwise-correctable items. Earlier completed runs can still be corrected.
Unavailable findings include those outside the verified prefix, those in a run
starting at a number other than 1, and corrections that would change digit
width or disagree with the verified run's numbering.
The existing lexical checker may report number-like text in unsupported
contexts; those diagnostics alone never authorize a correction.

=head1 INTERNAL HELPERS

=head2 _violations($paragraph_lines, %args)

Return diagnostic data together with source items and expected numbers for the
current snapshot. Share numbering semantics across check and correction paths.

=head2 _plain_text($text, $in_paragraph)

Return whether text satisfies the conservative plain-content whitelist.
An established paragraph may continue with a bracket-leading line.
C<_scan_context> separately verifies less-than signs against code spans and
potential link delimiters.

=head2 _scan_context($document)

Return two maps keyed by physical line number. The first gives verified run
indexes, first-item flags, and numeric start values. The second identifies
numeric paragraph continuations. The second map can extend past the edit
verification cutoff for a supported bullet continuation. Unsupported context
otherwise invalidates the pending run for edits and retains paragraph
continuations already identified.

=head2 _correction_plan(%args)

Combine current violations with verified run membership, start number,
expected-number agreement, and equal-width eligibility. Include a reason for
each refusal.

=cut
