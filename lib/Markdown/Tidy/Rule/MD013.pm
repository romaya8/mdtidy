package Markdown::Tidy::Rule::MD013;
use Moose;
use namespace::autoclean;
use Encode qw(decode encode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::Span;
use Markdown::Tidy::Edit;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD013',
        description           => 'Line length',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['line-length'],
        tags                  => ['line_length'],
        parameters            => {
            'line-length'                 => {type => 'integer', default => 80, min => 1},
            'ignore-code-blocks'          => {type => 'boolean', default => 0},
            'code-blocks'                 => {type => 'boolean', default => 1},
            'tables'                      => {type => 'boolean', default => 1},
            'headings'                    => {type => 'boolean', default => 1},
            'reflow-list-items'           => {type => 'boolean', default => 1},
            'treat-links-as-single-words' => {type => 'boolean', default => 0}
        },
    };
}

# In CommonMark, only an ordered list starting with 1 can interrupt a paragraph.
sub _cannot_interrupt {
    my ($text) = @_;
    return $text =~ /\A *([0-9]+)[.)](?: |\z)/ && $1 != 1;
}

# Whether a row leaves a paragraph open for the next one.
sub _is_prose {
    my ($text) = @_;
    return length($text) && !_block_start($text) && $text !~ /\A(?:=+|-+) *\z/;
}

sub _indented_lines {
    my ($doc, $lines, $continuations) = @_;
    my (%code,  @lists);
    my ($blank, $literal) = (1, 0);
    my $offset = 0;
    my $quote_depth = 0;
    # Set while the innermost list item has an open paragraph.
    my $paragraph = 0;
    for my $i (0 .. $#$lines) {
        my $fenced = $doc->is_fenced_byte($offset);
        $offset += length($lines->[$i]);
        if ($doc->is_protected_line($i + 1)) {
            @lists = ();
            ($blank, $literal, $quote_depth) = (1, 0, 0);
            next;
        }
        my $text = Markdown::Tidy::Role::Base::_expanded($lines->[$i]);
        $text =~ s/(?:\r\n|\r|\n)\z//;
        my $prefix = $text =~ s/\A((?: {0,3}> ?)+)// ? $1 : '';
        my $depth = () = $prefix =~ />/g;
        if ($depth != $quote_depth) {
            @lists = ();
            ($blank, $literal) = (1, 0);
            $quote_depth = $depth;
        }
        if ($fenced) {
            ($blank, $literal) = (1, 0);
            next;
        }
        if ($text =~ /\A *\z/) {$blank = 1; next}
        my ($indent) = $text =~ /\A( *)/;
        my $width = length $indent;
        my $depth_before = @lists;
        pop @lists while @lists && $width < $lists[-1];
        $paragraph = 0 if $blank || @lists < $depth_before;
        my $numeric = $paragraph && _cannot_interrupt($text);
        $continuations->{$i + 1} = $lists[-1] if $continuations && @lists;
        my $needed = (@lists ? $lists[-1] : 0) + 4;
        if ($width >= $needed && ($blank || $literal)) {
            $code{$i + 1} = 1;
            $literal = 1;
        }
        else {
            $literal = 0;
            if (!$numeric && $text =~ /\A *(?:[-+*]|[0-9]+[.)])( +)/ && $width < $needed) {
                my $padding = length($1) <= 4 ? length($1) : 1;
                my $minimum = length($&) - length($1) + $padding;
                push @lists, $minimum;
                # Excess marker padding can begin literal code immediately.
                $code{$i + 1} = $literal = 1 if length($1) >= 5;
                $paragraph = !$literal && _is_prose(substr($text, $minimum));
            }
            elsif (!$numeric) {
                $paragraph = @lists && ($blank || $paragraph) && _is_prose(substr($text, $width));
            }
        }
        $blank = 0;
    }
    return \%code;
}

sub _line_content {
    my ($line) = @_;
    $line =~ s/\A[ \t\r\n\f]+//;
    $line =~ s/\A(?:[*+-]|\d+[.)])[ \t]+//;
    return $line;
}

sub _indivisible_info {
    my ($content, $references) = @_;
    my $atoms = _list_words($content, 1);
    return unless $atoms && @$atoms == 1 && $atoms->[0][0] eq $content;
    return 'Inline code cannot be split safely' if $content =~ /\A`/;

    # Punctuation glued to a link stays part of the same indivisible word,
    # before it as well as after it. "[" is not stripped: it opens the link.
    (my $rest = $content) =~ s/\A[("'*_~\x{201C}\x{201E}\x{2018}\x{201A}\x{AB}\x{BB}\x{2039}\x{203A}]+//;
    my ($bracket, $inline_link, $reference) = _bracket_atom($rest);
    my $link = $rest =~ /\A(?:<https?:|https?:\/\/)/
        || (defined($bracket)
            && ($inline_link || ($references && $references->{_reference_label($reference)})));
    return $link ? 'Link cannot be split safely' : undef;
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $params = $args{params}            // {};
    my $limit  = $params->{'line-length'} // 80;
    my $ignore_code_blocks =
        ($params->{'ignore-code-blocks'} // 0) || !($params->{'code-blocks'} // 1);
    my $check_tables   = $params->{'tables'}                      // 1;
    my $check_headings = $params->{'headings'}                    // 1;
    my $treat_links    = $params->{'treat-links-as-single-words'} // 0;

    my $lines    = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $indented = _indented_lines($doc, $lines);
    my (%references, $offset);
    my %html;
    my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);
    $offset = 0;
    for my $i (0 .. $#$lines) {
        my $fenced = $doc->is_fenced_byte($offset);
        $offset += length($lines->[$i]);
        next if $fenced || $indented->{$i + 1};
        next if $i + 1 <= $fm_end;
        my $text = decode('UTF-8', $lines->[$i], FB_CROAK | Encode::LEAVE_SRC);
        if ($doc->is_protected_line($i + 1)) {
            $references{_reference_label($1)} = 1
                if $text =~ /\A {0,3}\[([^\[\]\\\r\n]+)\]:[ \t]*\S/;
            next;
        }
        next if _protect_html($text, \%html);
        $references{_reference_label($1)} = 1
            if $text =~ /\A {0,3}\[([^\[\]\\\r\n]+)\]:[ \t]*\S/;
    }
    my @diagnostics;
    my $line_no = 0;

    for my $raw_line (@$lines) {
        $line_no++;
        next if $doc->is_protected_line($line_no);
        if ($ignore_code_blocks && $doc->is_fenced_line($line_no)) {
            next;
        }
        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $decoded = eval {decode('UTF-8', $raw, FB_CROAK)};
        $decoded = $raw if $@;

        if (length($decoded) <= $limit) {
            next;
        }

        # Check headings
        if (!$check_headings) {
            next if $decoded =~ /^\s*#{1,6}(?:\s|\z)/;
            # setext underline
            next if $decoded =~ /^\s*(?:=+|-+)\s*$/;
        }

        # Check tables
        if (!$check_tables) {
            next if $decoded =~ /^\s*\|/ || ($decoded =~ /\|.*\|/);
        }

        # Check single-word line exemption
        my $content = _line_content($decoded);

        if ($treat_links) {
            $content =~ s/\[.*?\](?:\(.*?\)|\[.*?\])/LINK/g;
            $content =~ s/<[^\s>]+>/LINK/g;
        }

        my $info =
              $doc->is_fenced_line($line_no) ? 'Code block cannot be wrapped safely'
            : $indented->{$line_no}          ? 'Indented code cannot be wrapped safely'
            : _indivisible_info($content, \%references);
        next if !defined($info) && $content !~ /[ \t\r\n\f]/;
        push @diagnostics,
            {
            rule    => 'MD013',
            line    => $line_no,
            column  => 1,
            policy  => $self->default_policy,
            message => defined($info) ? "Line length: $info" : 'Line length',
            defined($info) ? (informational => 1) : (),
            correction => {
                status  => 'not-requested',
                message => undef,
            },
            };
    }

    return \@diagnostics;
}

sub _block_start {
    my ($text) = @_;
    return $text =~
        /\A(?:[ \t]|\#{1,6}(?: |\z)|>|[-+*](?: |\z)|[0-9]+[.)](?: |\z)|[-=*_]{3,}(?: |\z)|`{3}|~{3})/;
}

sub _wrap_paragraph {
    my ($bytes, $limit, $start, $spans) = @_;
    $spans //= [];
    my $text  = decode('UTF-8', $bytes, FB_CROAK | Encode::LEAVE_SRC);
    my $lines = Markdown::Tidy::Util::Bytes::lines($text);
    return unless @$lines;
    my ($first_body) = $lines->[0] =~ /\A(.*?)(\r\n|\r|\n)?\z/s;
    # Quote markers, or the uniform indentation of a list-item continuation
    # paragraph, are repeated on every wrapped line.
    my $prefix = $first_body =~ /\A((?: {0,3}> ?)+| +)/ ? $1 : '';
    return if $limit - length($prefix) < 1;
    my (@content, %endings);
    my $final_ending = '';
    my $offset     = $start // 0;
    my $span_index = 0;
    for my $line (@$lines) {
        my ($raw, $ending) = $line =~ /\A(.*?)(\r\n|\r|\n)?\z/s;
        my $row_end = $offset + length encode('UTF-8', $raw);
        $offset += length encode('UTF-8', $line);
        $final_ending = $ending // '';
        $endings{$ending}++ if defined $ending;
        return unless substr($raw, 0, length($prefix)) eq $prefix;
        my $content = substr($raw, length($prefix));
        return if $content =~ /\A *\z/;
        # A line break inside a verified code span is no hard break.
        ++$span_index while $span_index < @$spans && $spans->[$span_index][1] <= $row_end;
        my $in_span = $span_index < @$spans && $spans->[$span_index][0] < $row_end;
        # Preserve containers, indentation, hard breaks and inline syntax whose
        # whitespace semantics cannot be inferred from ordinary prose.
        return if _block_start($content) || (!$in_span && $content =~ / {2,}\z/);
        return if $content                           =~ /\A(?:=+|-+) *\z/;
        # A leading link reference or footnote definition is not a paragraph;
        # wrapping its title would change the rendered attribute value.
        return if !@content && $content =~ /\A\[[^\]]+\]:/;
        push @content, $raw;
    }
    return if keys(%endings) > 1;
    return $bytes unless grep {length($_) > $limit} @content;
    my ($ending) = keys %endings;
    $ending //= "\n";
    # Tokenize each physical line independently: joining first could turn a
    # multiline code span into a single-line span and change its value. A
    # verified multiline span is masked, so its rows form one logical line.
    my ($masked, $span_texts) = @$spans ? _mask_spans($bytes, $start, $spans) : ($text, []);
    return if !defined($masked) || _pipe_in_span($bytes, $start, $spans);
    my @words;
    for my $line (@{Markdown::Tidy::Util::Bytes::lines($masked)}) {
        (my $raw = $line) =~ s/(?:\r\n|\r|\n)\z//;
        my $words = _list_words(substr($raw, length $prefix), 1) or return;
        push @words, map {[_unmask($_->[0], $span_texts), ' ']} @$words;
    }
    my $wrapped = _fill(\@words, $prefix, $prefix, $limit, $ending);
    return unless defined $wrapped;
    # A new line can turn prose into a list, heading or thematic break.
    return if grep {
        my $content = substr($_, length $prefix);
        _block_start($content) || $content =~ /\A(?:=+|-+) *\z/
    } split /\r\n|\r|\n/, $wrapped;
    return encode('UTF-8', $wrapped . $final_ending, FB_CROAK);
}

sub _protect_html {
    my ($text, $state) = @_;
    if (!defined($state->{tag}) && !defined($state->{terminator})) {
        if ($text =~ /\A {0,3}(<!--|<\?|<!\[CDATA\[|<![A-Za-z])/) {
            my $opener = $1;
            $state->{terminator} =
                  $opener eq '<!--'      ? '-->'
                : $opener eq '<?'        ? '?>'
                : $opener eq '<![CDATA[' ? ']]>'
                :                          '>';
        }
        elsif ($text =~ /\A {0,3}<([A-Za-z][A-Za-z0-9-]*)(?:\s|>|\z)/) {
            $state->{tag}   = lc $1;
            $state->{depth} = 0;
        }
        else {return 0}
    }
    if (defined $state->{terminator}) {
        delete $state->{terminator} if index($text, $state->{terminator}) >= 0;
    }
    else {
        my $tag = $state->{tag};
        $state->{depth} += () = $text =~ /<\Q$tag\E(?=[ \t>\/]|\z)/ig;
        $state->{depth} -= () = $text =~ m{</\Q$tag\E\s*>}ig;
        delete $state->{tag} if $state->{depth} <= 0;
    }
    return 1;
}

sub _reference_label {
    my ($label) = @_;
    $label = lc $label;
    $label =~ s/\s+/ /g;
    $label =~ s/\A | \z//g;
    return $label;
}

sub _bracket_atom {
    my ($text)   = @_;
    my $brackets = qr/(\[(?:[^\[\]\\\r\n]|\\[^\r\n]|(?1))*\])/;
    my $parens   = qr/(\((?:[^()\\\r\n]|\\[^\r\n]|(?1))*\))/;
    return unless $text =~ s/\A!?$brackets//;
    my $atom = $&;
    (my $reference = $atom) =~ s/\A!?\[|\]\z//g;
    my $inline = $text =~ s/\A$parens//;
    if ($inline) {
        $atom .= $&;
    }
    elsif ($text =~ s/\A$brackets//) {
        my $suffix = $&;
        $atom .= $suffix;
        $reference = substr($suffix, 1, length($suffix) - 2) if length($suffix) > 2;
    }
    return wantarray ? ($atom, $inline ? 1 : 0, $reference) : $atom;
}

sub _list_words {
    my ($text, $inline) = @_;
    my (@words, $word);
    my $gap = '';
    $word = '';
    while (length $text) {
        if ($text =~ s/\A +//) {
            push @words, [$word, $gap] if length $word;
            $word = '';
            $gap  = $&;
        }
        elsif ($text =~ s/\A(`+)//) {
            my $ticks = $1;
            return unless $text =~ s/\A(.*?)(?<!`)\Q$ticks\E(?!`)//s;
            $word .= $ticks . $1 . $ticks;
        }
        elsif ($inline && $text =~ /\A!?\[/) {
            my $atom = _bracket_atom($text);
            return unless defined $atom;
            $word .= $atom;
            substr($text, 0, length($atom), '');
        }
        elsif ($inline && $text =~ s/\A<https?:\/\/[^<>\s]+>//) {
            $word .= $&;
        }
        else {
            return if $text =~ /\A[\t\f\[\]<>|\\\r\n]/;
            $word .= substr($text, 0, 1, '');
        }
    }
    push @words, [$word, $gap] if length $word;
    return \@words;
}

# A private-use character stands in for each verified multiline code span
# while the surrounding text is tokenized; units containing it are refused.
my $PLACEHOLDER       = "\x{E000}";
my $PLACEHOLDER_BYTES = encode('UTF-8', $PLACEHOLDER);

sub _mask_spans {
    my ($bytes, $start, $spans) = @_;
    return if index($bytes, $PLACEHOLDER_BYTES) >= 0;
    my ($masked, $cursor, @span_texts) = ('', 0);
    for my $span (@$spans) {
        my ($from, $to) = map {$_ - $start} @$span;
        # Sorted spans must lie inside the unit; refuse anything else.
        return if $from < $cursor || $to > length $bytes;
        $masked .= substr($bytes, $cursor, $from - $cursor) . $PLACEHOLDER_BYTES;
        push @span_texts,
            decode('UTF-8', substr($bytes, $from, $to - $from), FB_CROAK | Encode::LEAVE_SRC);
        $cursor = $to;
    }
    $masked .= substr($bytes, $cursor);
    return (decode('UTF-8', $masked, FB_CROAK | Encode::LEAVE_SRC), \@span_texts);
}

# In GFM, rows inside a CommonMark code span can form a table, so a unit with
# a pipe inside a span is kept.
sub _pipe_in_span {
    my ($bytes, $start, $spans) = @_;
    return grep {index(substr($bytes, $_->[0] - $start, $_->[1] - $_->[0]), '|') >= 0} @$spans;
}

sub _unmask {
    my ($text, $span_texts) = @_;
    # Without masked spans, a literal placeholder character is ordinary text.
    $text =~ s/$PLACEHOLDER/shift @$span_texts/ge if @$span_texts;
    return $text;
}

sub _overlong {
    my ($text, $limit) = @_;
    return grep {length($_) > $limit} split /\r\n|\r|\n/, $text;
}

sub _has_overlong_prose {
    my ($text, $limit) = @_;
    return grep {
        my $content = _line_content($_);
        $content =~ /[ \t\r\n\f]/ && !_indivisible_info($content)
    } _overlong($text, $limit);
}

# Fill rows greedily. A word may contain the line breaks of a multiline code
# span; the row then continues after the span's last break, whose original
# row prefix is part of the word. Words in $row_starts may start a row although
# they look like a list marker.
sub _fill {
    my ($words, $prefix, $indent, $limit, $ending, $row_starts) = @_;
    my (@wrapped, $body);
    $body = '';
    my $width = length $prefix;
    for my $token (@$words) {
        my ($word, $gap) = @$token;
        my ($head) = $word =~ /\A([^\r\n]*)/;
        if (length($body) && $width + length($gap . $head) > $limit) {
            push @wrapped, $prefix . $body;
            ($prefix, $body, $width) = ($indent, '', length $indent);
            # A moved word, including an expanded code span, starts the row.
            return if _block_start($word) && !($row_starts && $row_starts->{$word});
        }
        $width += length($body) ? length($gap . $word) : length($word);
        $width = length($1) if $word =~ /[\r\n]([^\r\n]*)\z/;
        $body .= (length($body) ? $gap : '') . $word;
    }
    push @wrapped, $prefix . $body;
    return join($ending, @wrapped);
}

sub _wrap_list_text {
    my ($text, $prefix, $indent, $limit, $ending, $span_texts, $row_starts) = @_;
    my $words = _list_words($text, 1) or return;
    my @pending = @{$span_texts // []};
    $_->[0] = _unmask($_->[0], \@pending) for @$words;
    return _fill($words, $prefix, $indent, $limit, $ending, $row_starts);
}

sub _wrap_list_item {
    my ($item, $limit, $ending, $reflow, $long) = @_;
    my $rows = $item->{lines};
    return if grep {!_list_words($_->[0], 1)} @$rows;
    if ($reflow && $long) {
        return if grep {$_->[0] =~ / {2,}\z/} @$rows;
        my $wrapped = _wrap_list_text(join(' ', map {$_->[0]} @$rows),
            $item->{prefix}, $item->{indent}, $limit, $ending,
            [map {@{$_->[4] // []}} @$rows], $item->{row_starts});
        return unless defined $wrapped;
        return $wrapped . $rows->[-1][1];
    }

    my @wrapped;
    for my $row (@$rows) {
        my ($content, $end, $prefix, undef, $span_texts) = @$row;
        my $line = _unmask($prefix . $content, [@{$span_texts // []}]);
        if (_overlong($line, $limit)) {
            $line = _wrap_list_text($content, $prefix, $item->{indent}, $limit, $ending,
                $span_texts, $item->{row_starts});
            return unless defined $line;
        }
        push @wrapped, $line . $end;
    }
    return join('', @wrapped);
}

# Join the physical rows of an item that a multiline code span connects. Each
# logical row keeps the prefix of its first physical row and the decoded
# texts of the spans masked in it.
sub _spanned_rows {
    my ($item, $item_bytes, $from, $spans) = @_;
    my ($masked, $span_texts) = _mask_spans($item_bytes, $from, $spans) or return;
    my ($index, @starts) = (0);
    for my $row (@{$item->{lines}}) {
        ++$index while $index < @$spans && $spans->[$index][1] <= $row->[3];
        push @starts, $row unless $index < @$spans && $spans->[$index][0] < $row->[3];
    }
    my $lines = Markdown::Tidy::Util::Bytes::lines($masked);
    return unless @$lines == @starts;
    my @rows;
    for my $i (0 .. $#$lines) {
        my ($body, $end) = $lines->[$i] =~ /\A(.*?)(\r\n|\r|\n)?\z/s;
        my $prefix = $starts[$i][2];
        return unless substr($body, 0, length $prefix) eq $prefix;
        my $count = () = $body =~ /$PLACEHOLDER/g;
        push @rows, [substr($body, length $prefix), $end // '', $prefix,
            $starts[$i][3], [splice @$span_texts, 0, $count]];
    }
    return \@rows;
}

# Wrap a list item containing verified multiline code spans. Return nothing
# when unsupported syntax retains the whole group; otherwise return the item's
# replacement bytes and whether the correction may be claimed.
sub _wrap_spanned_item {
    my ($item, $original, $from, $spans, $limit, $ending, $reflow, $long) = @_;
    my $rows = $item->{lines};
    my $logical = _spanned_rows($item, $original, $from, $spans) or return;
    return if grep {
        !_list_words($_->[0], 1) || ($reflow && $long && $_->[0] =~ / {2,}\z/)
    } @$logical;
    # A pipe inside a span may form a GFM table; keep only this item.
    return ($original, 0) if _pipe_in_span($original, $from, $spans);
    # Span rows keep their prefix bytes, so new continuation rows must use the
    # same indentation; otherwise retain the item.
    return ($original, 0) if grep {$_->[2] ne $item->{indent}} @$rows[1 .. $#$rows];
    my $wrapped = _wrap_list_item({%$item, lines => $logical}, $limit, $ending, $reflow, $long);
    return ($original, 0) unless defined $wrapped;
    my $replacement = encode('UTF-8', $wrapped, FB_CROAK | Encode::LEAVE_SRC);
    # Claim only corrections that leave no overlong row in the item.
    return ($replacement, $replacement ne $original && !_overlong($wrapped, $limit));
}

# Use the receiving item's original width, or borrow from its next sibling.
sub _repair_list_indent {
    my ($item, $next) = @_;
    return $item->{continuation} if defined $item->{continuation};
    my $minimum = $item->{minimum};
    if ($next && $next->{base} eq $item->{base} && $next->{delimiter} eq $item->{delimiter}) {
        my $donor = $next->{continuation};
        return $donor if defined($donor) && length($donor) >= $minimum
            && length($donor) <= $minimum + 3;
    }
    return ' ' x $minimum;
}

# Give each item without a continuation the indentation its siblings agree on.
sub _adopt_sibling_indents {
    my ($items) = @_;
    my (%open, @lists);
    for my $item (@$items) {
        my $level = length $item->{base};
        # A shallower item ends deeper lists; another delimiter starts a new one.
        delete @open{grep {$_ > $level} keys %open};
        my $list = $open{$level};
        if (!$list || $list->{delimiter} ne $item->{delimiter}) {
            $list = $open{$level} = {delimiter => $item->{delimiter}};
            push @lists, $list;
        }
        push @{$list->{items}}, $item;
        $list->{indents}{$item->{continuation}} = 1 if defined $item->{continuation};
    }
    for my $list (@lists) {
        my ($indent, @others) = keys %{$list->{indents} // {}};
        next if !defined($indent) || @others;
        for my $item (grep {!defined $_->{continuation}} @{$list->{items}}) {
            $item->{indent} = $indent
                if length($indent) >= $item->{minimum}
                && length($indent) < length($item->{prefix}) + 4;
        }
    }
    return;
}

# Whether a row that looks like an ordered item continues the item's paragraph.
sub _is_continuation {
    my ($item, $body) = @_;
    return 0 unless _cannot_interrupt($body);
    my ($indent) = $body =~ /\A( *)/;
    return length($indent) >= $item->{minimum}
        && $item->{lines}[-1][0] !~ /\A(?:=+|-+)[ \t]*\z/;
}

sub _wrap_list {
    my ($bytes, $limit, $reflow, $start, $spans, $coverage, $keep_lazy) = @_;
    $start //= 0;
    $spans //= [];
    my $offset = $start;
    my (@items, %endings, $has_repairs, $has_setext);
    for my $raw (@{Markdown::Tidy::Util::Bytes::lines($bytes)}) {
        my $row_start = $offset;
        $offset += length($raw);
        my $line = decode('UTF-8', $raw, FB_CROAK | Encode::LEAVE_SRC);
        my ($body, $ending) = $line =~ /\A(.*?)(\r\n|\r|\n)?\z/s;
        $ending //= '';
        $endings{$ending}++ if length $ending;
        my $numeric = @items && $items[-1]{has_paragraph} && _is_continuation($items[-1], $body);
        if (!$numeric && $body =~ /\A( *)([-+*]|[0-9]+[.)])( +)(.*)\z/) {
            my ($base, $marker, $space, $content) = ($1, $2, $3, $4);
            return if !@items && length($base) > 3;
            return if $body =~ /\A *(?:[-*] *){3,}\z/;
            my $prefix  = $base . $marker . $space;
            my $minimum = length $prefix;
            my $task    = $content =~ s/\A(\[[ xX]\] +)//;
            $prefix .= $1 if $task;
            return        if !$task && $content =~ /\A\[[^\]]+\]:/;
            return        if _block_start($content);
            # A checkbox alone can leave a following lazy row outside the item.
            my $has_paragraph = length($content) && $content !~ /\A\[[ xX]\]\z/
                && length($marker) <= 10 && length($space) <= 4;
            push @items,
                {
                    prefix        => $prefix,
                    minimum       => $minimum,
                    base          => $base,
                    delimiter     => substr($marker, -1),
                    has_paragraph => $has_paragraph,
                    task          => $task,
                    indent        => ' ' x $minimum,
                    start         => $row_start,
                    lines         => [[$content, $ending, $prefix, $row_start]],
                };
        }
        else {
            return unless @items && $body =~ /\A( *)(\S.*)\z/;
            my ($indent, $content) = ($1, $2);
            my $item = $items[-1];
            return if !$numeric && _block_start($content);
            # The number already starts a row here, so it may do so again.
            $item->{row_starts}{$1} = 1 if $numeric && $content =~ /\A(\S+)/;
            $has_setext ||= $content =~ /\A(?:=+|-+)[ \t]*\z/;
            my $row = [$content, $ending, $indent, $row_start];
            if (length($indent) < $item->{minimum}) {
                return if $keep_lazy || !$item->{has_paragraph};
                push @{$item->{repairs}}, $row;
                $has_repairs = 1;
            }
            else {
                if (length($indent) >= length($item->{prefix}) + 4) {
                    my $link_only = _bracket_atom($item->{lines}[0][0]);
                    return if !defined($link_only) || $link_only ne $item->{lines}[0][0];
                }
                # Additional indentation may introduce literal code or another block.
                $item->{continuation} //= $indent;
                return if $indent ne $item->{continuation};
            }
            push @{$item->{lines}}, $row;
        }
    }
    return if keys(%endings) > 1;
    return if $has_repairs && $has_setext;
    my ($ending) = keys %endings;
    $ending //= "\n";
    my (@output, @changed);
    my $partial = @$spans || $has_repairs;
    my $span_index = 0;
    _adopt_sibling_indents(\@items);
    my $task_indent = $items[0] && $items[0]{task} ? $items[0]{continuation} : undef;
    for my $i (0 .. $#items) {
        my $item = $items[$i];
        my $rows = $item->{lines};
        my $repairs = $item->{repairs};
        my $from = $item->{start};
        my $to   = $i < $#items ? $items[$i + 1]{start} : $offset;
        my $original = $partial ? substr($bytes, $from - $start, $to - $from) : undef;
        my @item_spans;
        while ($span_index < @$spans && $spans->[$span_index][0] < $to) {
            my $span = $spans->[$span_index++];
            return if $span->[0] < $from || $span->[1] > $to;
            push @item_spans, $span;
        }
        if ($repairs) {
            $item->{indent} = _repair_list_indent($item, $items[$i + 1]);
            # The span-aware path checks original prefixes against this width.
            if (!@item_spans) {
                $_->[2] = $item->{indent} for @$repairs;
            }
        }
        else {
            # An existing task continuation establishes alignment for flat siblings.
            if (defined($task_indent) && $item->{base} eq $items[0]{base}) {
                $item->{indent} = $task_indent;
            }
            elsif (defined($item->{continuation})) {
                $item->{indent} = $item->{continuation};
            }
        }
        my $long = grep {length($_->[0] . $_->[2]) > $limit} @$rows;
        my ($replacement, $claimed);
        if (@item_spans) {
            ($replacement, $claimed) = _wrap_spanned_item($item, $original, $from,
                \@item_spans, $limit, $ending, $reflow, $long) or return;
        }
        else {
            my $wrapped = _wrap_list_item($item, $limit, $ending, $reflow, $long);
            return unless defined $wrapped;
            $replacement = encode('UTF-8', $wrapped, FB_CROAK | Encode::LEAVE_SRC);
            $claimed = $partial && $replacement ne $original
                && (!$has_repairs || !_has_overlong_prose($wrapped, $limit));
        }
        # A standalone equals or dash row can turn the paragraph into a heading.
        return if $has_repairs && $replacement ne $original
            && $replacement =~ /(?:\r\n|\r|\n) +(?:=+|-+)[ \t]*(?=\r\n|\r|\n|\z)/;
        push @output, $replacement;
        push @changed, [$from, $to] if $claimed;
    }
    my $output = join('', @output);
    if ($has_repairs && !$reflow) {
        my $hard_break = qr/(?<! ) {2,}+(?=[\r\n])/;
        my $old_breaks = () = $bytes =~ /$hard_break/g;
        my $new_breaks = () = $output =~ /$hard_break/g;
        return if $new_breaks < $old_breaks;
    }
    $$coverage = \@changed if $coverage && $partial;
    return $output;
}

sub _wrap_continuation_list {
    my ($bytes, $limit, $reflow, $minimum, $start, $spans, $coverage) = @_;
    return unless defined $minimum;
    return unless $bytes =~ /\A( +)\S/ && length($1) == $minimum;
    my $lines = Markdown::Tidy::Util::Bytes::lines($bytes);
    my (%endings, $split);
    for my $i (0 .. $#$lines) {
        $endings{$1}++ if $lines->[$i] =~ /(\r\n|\r|\n)\z/;
        if (!defined($split) && $i && $lines->[$i] =~ /\A( {0,3})(?:[-+*]|[0-9]+[.)]) +\S/
            && length($1) < $minimum) {
            $split = $i;
        }
    }
    return if !defined($split) || keys(%endings) > 1;
    # Both halves must pass their usual checks; otherwise retain the entire
    # group, including syntax or inline atoms crossing the boundary. A
    # paragraph without an overlong row is kept as is without inline checks.
    my $original_paragraph = join('', @$lines[0 .. $split - 1]);
    my $paragraph = _wrap_paragraph($original_paragraph, $limit);
    return unless defined $paragraph;
    my $list_start = $start + length($original_paragraph);
    my $list_coverage;
    my $list = _wrap_list(join('', @$lines[$split .. $#$lines]), $limit, $reflow,
        $list_start, undef, \$list_coverage, scalar @$spans);
    return unless defined $list;
    if ($list_coverage) {
        unshift @$list_coverage, [$start, $list_start]
            if $paragraph ne $original_paragraph
            && !_has_overlong_prose(decode('UTF-8', $paragraph, FB_CROAK | Encode::LEAVE_SRC), $limit);
        $$coverage = $list_coverage;
    }
    return $paragraph . $list;
}

# Return the spans overlapping [$from, $to). Segments are visited in document
# order, so the shared index only moves forward.
sub _spans_between {
    my ($spans, $index, $from, $to) = @_;
    ++$$index while $$index < @$spans && $spans->[$$index][1] <= $from;
    my $next = $$index;
    ++$next while $next < @$spans && $spans->[$next][0] < $to;
    return @$spans[$$index .. $next - 1];
}

sub _corrections {
    my ($self, %args) = @_;
    my $doc       = $args{document};
    my $limit     = ($args{params} // {})->{'line-length'}       // 80;
    my $reflow    = ($args{params} // {})->{'reflow-list-items'} // 1;
    my $findings  = $self->check(%args);
    # Indented code lines are reported too, but must never be rewrapped.
    my %continuations;
    my $indented  = _indented_lines($doc, Markdown::Tidy::Util::Bytes::lines($doc->bytes), \%continuations);
    my %long_line = map {$_->{line} => 1} grep {!$indented->{$_->{line}}} @$findings;
    my @edits;
    my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);
    my %html;
    my $multiline_spans;
    my $span_index = 0;

    for my $block (@{$doc->blocks}) {
        next if $doc->is_protected_span($block->start_byte, $block->end_byte);
        my $lines     = $block->lines;
        my $protected = $block->first_line <= $fm_end;
        next if @{$block->fences};
        my $has_finding = 0;
        for my $i (0 .. $#$lines) {
            (my $text = $lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;
            $has_finding ||= $long_line{$block->first_line + $i};
            $protected = 1 if $indented->{$block->first_line + $i};
            # Update literal-region state even if another line already made
            # this group ineligible, so closing markers can resume later prose.
            $protected = 1 if _protect_html($text, \%html);
        }
        next if $protected || !$has_finding;
        # A blockquote block holds several paragraphs separated by bare ">"
        # lines; wrap each paragraph segment on its own. _wrap_paragraph leaves
        # segments without an overlong line unchanged.
        my ($start, @segments) = ($block->start_byte);
        my $segment_start = $start;
        for my $i (0 .. $#$lines) {
            my $end = $start + length $lines->[$i];
            if ($lines->[$i] =~ /\A(?: {0,3}>)+[ \t]*(?:\r\n|\r|\n)?\z/) {
                push @segments, [$segment_start, $start] if $start > $segment_start;
                $segment_start = $end;
            }
            $start = $end;
        }
        push @segments, [$segment_start, $start] if $start > $segment_start;
        for my $segment (@segments) {
            my ($from, $to) = @$segment;
            my $bytes = substr($doc->bytes, $from, $to - $from);
            my ($replacement, $coverage, @spans);
            if (index($bytes, '`') >= 0) {
                $multiline_spans //= [
                    map {[$_->{start_byte}, $_->{end_byte}]}
                    grep {$_->{raw} =~ /[\r\n]/}
                    @{Markdown::Tidy::Util::Span::find_code_spans($doc)}
                ];
                @spans = _spans_between($multiline_spans, \$span_index, $from, $to);
            }
            if ($bytes =~ /\A {0,3}(?:[-+*]|[0-9]+[.)]) +/) {
                $replacement = _wrap_list($bytes, $limit, $reflow, $from, \@spans, \$coverage);
            }
            else {
                $replacement = _wrap_paragraph($bytes, $limit, $from, \@spans);
                # Claim only corrections that leave no overlong row.
                $coverage = [] if defined($replacement) && @spans
                    && _overlong(decode('UTF-8', $replacement, FB_CROAK | Encode::LEAVE_SRC), $limit);
            }
            if (!defined $replacement) {
                $coverage    = undef;
                $replacement = _wrap_continuation_list($bytes, $limit, $reflow,
                    $continuations{$block->first_line}, $from, \@spans, \$coverage);
            }
            next unless defined($replacement) && $replacement ne $bytes;
            next unless $doc->can_replace($from, $to, $replacement);
            push @edits, [$from, $to, $replacement, $coverage];
        }
    }
    return \@edits;
}

sub assess {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    my $edits       = $self->_corrections(%args);
    my $lines       = Markdown::Tidy::Util::Bytes::lines($args{document}->bytes);
    my @offsets     = (0);
    push @offsets, $offsets[-1] + length($_) for @$lines;
    my @coverage = map {$_->[3] ? @{$_->[3]} : [$_->[0], $_->[1]]} @$edits;
    my $range = 0;
    for my $d (@$diagnostics) {
        next if $d->{informational};
        ++$range while $range < @coverage && $coverage[$range][1] <= $offsets[$d->{line} - 1];
        next if $range < @coverage && $coverage[$range][0] < $offsets[$d->{line}];
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Safe paragraph wrapping is unavailable for this line'
        };
    }
    return {diagnostics => $diagnostics};
}

sub tidy {
    my ($self, %args) = @_;
    my $doc   = $args{document};
    my $edits = $self->_corrections(%args);
    # Editing from the end keeps all remaining before-snapshot byte spans valid.
    for my $edit (reverse @$edits) {
        $doc->apply_edit(
            Markdown::Tidy::Edit->new(
                rule_id     => 'MD013',
                revision    => $doc->revision,
                start_byte  => $edit->[0],
                end_byte    => $edit->[1],
                replacement => $edit->[2],
                reason      => 'Wrap paragraph lines.',
            )
        );
    }
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        next if $d->{informational};
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Safe paragraph wrapping is unavailable for this line',
        };
    }
    return {
        diagnostics => $diagnostics,
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD013 - Line length

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD013->new;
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

Check line length with code-block, table, heading, and link exceptions. The
count is the number of decoded Unicode code points before the physical line
terminator, including source markup and indentation. A tab counts as one
character. Count neither UTF-8 bytes, grapheme clusters, nor terminal display
cells; tabs are not expanded.

Exempt a whole single-word line, including one preceded by spaces, tabs,
line breaks, or form feeds, or a recognized unordered/ordered list marker and
whitespace. A word contains none of U+0009, U+000A, U+000C, U+000D, or U+0020.
This is a whole-line
exception; lack of whitespace after the length limit alone is insufficient.
The configured code-block, table, heading, and link exceptions still apply.
Either C<ignore-code-blocks=true> or C<code-blocks=false> skips recognized
fenced code; indented code is still checked.

Overlong fenced or recognized indented code, a standalone inline-code span,
and a standalone indivisible link produce informational findings. A link
with punctuation directly before or after it, such as C<[guide](guide.md):>
or C<([guide](guide.md)).>, is still a standalone link because no whitespace
separates them. Opening punctuation is any run of parentheses, straight or
typographic quotes (including low and angle quotes), and the emphasis and
strikethrough markers C<*>, C<_> and C<~>. A bare HTTP(S) URL or autolink
with such punctuation, such as one in parentheses, counts the same way. These
informational findings retain their configured policy but do not make the
result invalid, count as warnings, or request correction retries. The CLI
shows them only with C<-v> or C<--verbose>. Prose surrounding inline
constructs remains subject to wrapping or an unavailable-correction
diagnostic. This distinction does not suppress
other rules, such as code-language or code-style checks.
Bracketed prose alone is not a link exemption. Reference-style links require
a recognized definition; inline destinations and HTTP autolinks are recognized
directly.
Definition lookup excludes initial frontmatter, fenced and indented code,
and protected HTML regions, including comments.

For example, C<ä ä> has length 3 despite five UTF-8 bytes; C<a界 b> has
length 4 despite a wider terminal rendering. C<a> followed by U+0301, one
space, and C<b> has length 4 despite three graphemes. C<a>, TAB, C<b c>
has length 5. Compare these counts with C<line-length> before applying the
specified applicability exceptions.

=head1 RULE METADATA

Rule ID: C<MD013>.

Alias: C<line-length>.

Tags: C<line_length>.

=head1 PARAMETERS

=over 4

=item C<line-length> (positive integer; default 80)

Maximum physical-line length in Unicode code points.

=item C<ignore-code-blocks> (boolean; default false)

Skip recognized fenced-code lines when true.

=item C<code-blocks> (boolean; default true)

Skip recognized fenced-code lines when false. Either this setting or
C<ignore-code-blocks> can enable the exemption.

=item C<tables> (boolean; default true)

When false, skip lines beginning with a pipe after whitespace or containing
at least two pipes.

=item C<headings> (boolean; default true)

When false, skip ATX marker lines and Setext underline lines. A Setext text
line remains subject to the length check.

=item C<treat-links-as-single-words> (boolean; default false)

Treat recognized inline links, reference links, and angle-bracket tokens as
single words when testing the whole-line single-word exemption. This does not
reduce the measured source length.

=item C<reflow-list-items> (boolean; default true)

Join existing soft line breaks within a list item containing an overlong line
before wrapping. Set to false to wrap each overlong list line independently
and preserve existing line breaks. Never join separate items or nested lists.

=back

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Reflow ordinary paragraphs containing an applicable overlong line, then return
diagnostics for the current document with a C<continue> scheduler action.
Join soft line breaks with spaces and greedily fill lines up to C<line-length>,
counting Unicode code points. Never split a word; a word longer than the limit
occupies its own line and retains the single-word exemption. As in list
wrapping, inline code spans, links, images, reference links, bracket text, and
HTTP(S) autolinks are indivisible parts of a word.

Paragraphs whose lines already fit remain unchanged. Preserve blank separators,
consistent LF, CRLF, or CR terminators, and the presence or absence of a final
terminator. A single-line paragraph without a terminator uses LF for new breaks.
Edits are attributed to MD013 through the document's sequential edit history.

Wrap ordinary ordered, unordered, and checkbox list items. Keep inline code
spans, including their internal spaces and backtick delimiters, intact. Existing
spaces count toward the wrap decision; discard spaces at inserted breaks and
trailing spaces on wrapped lines. Lines that already fit remain unchanged.

Use the indentation of the item's first continuation line for inserted lines.
When the first task item's existing continuation establishes indentation,
align flat sibling continuations to that indentation; nested levels retain
their own alignment. Keep links indivisible, including their labels,
destinations, titles and reference labels. Bracket text such as C<[UNKNOWN]>
is also retained as one token.
If the item has no continuation line, use the continuation indentation of its
siblings in the same list group, provided they all agree, it is at least the
width of the item's list marker and following spaces, and it is less than four
spaces beyond the item's prefix. Siblings share the leading indentation and
the marker character or number delimiter; nested levels and lists under other
parents are considered separately.
Otherwise, align inserted lines with the item's text: two spaces for C<- Text>,
three for C<1. Text>, plus the item's own indentation. A checkbox counts as
text. C<MD007-indent> sets the nesting of lists and has no effect here.

A continuation line at or past the item's content column that starts with a
number other than 1 and C<.> or C<)>, such as C<2009. more text>, is prose: in
CommonMark, only an ordered list starting with 1 can interrupt a paragraph. It
is joined and wrapped with the rest of the item. A less-indented marker still
starts a sibling item, and C<1.> starts a nested list.

When a list group needs wrapping, align unindented or under-indented prose
that continues an item paragraph. Use a valid continuation width already
present in the item. Otherwise use the immediately following sibling's valid
continuation width when it fits the item. If neither supplies a width, align
the line with the item's text. This also repairs a short item's indentation
when it would otherwise block a sibling's wrap.

=head1 CORRECTION LIMITS

Paragraph reflow is conservative: retain content groups containing headings, Setext
underlines, indentation, tables, tabs, form feeds, hard
breaks, backslashes, unbalanced square brackets, or angle brackets other than
HTTP(S) autolinks, outside code spans. Bracket syntax must close on the same
physical line, so a link label or destination spanning lines prevents reflow.
A group whose first line starts with a link reference or footnote definition
(C<[label]:>) is retained, because wrapping a title would change its value. Quoted
paragraphs with consistent blockquote prefixes are reflowed while preserving their
prefixes; a quote line holding only the marker (C<< > >>) separates paragraphs,
and each quoted paragraph is reflowed on its own. Lazy quote continuations,
inconsistent quote prefixes, and nested block syntax inside quotes prevent
reflow. A paragraph whose lines share the same leading spaces, such as a later
paragraph of a list item, is reflowed with that indentation; indented code is
never reflowed. A later paragraph at its enclosing item's content indentation
may be followed immediately by a less-indented sibling list item. When list
context is established, wrap the paragraph and following list separately, using
their respective continuation indentation. Both segments must satisfy the
usual safety checks, and mixed line terminators anywhere in the group prevent
this correction. A paragraph that already fits is kept unchanged, so its
inline syntax does not prevent wrapping the list. A content group ends at an
empty physical line or fence boundary. This also preserves lazy container
continuations and inline constructs whose whitespace could be significant. Mixed line terminators within a group prevent reflow.
Matched single-line code spans remain indivisible, preserving their internal
whitespace and backtick delimiters. Unmatched spans prevent reflow.

A verified multiline code span inside a paragraph, quoted paragraph or list
item is an indivisible part of its word. Its bytes are kept, including each
line break and the prefix of the following row, because renderers differ in
whether they strip that indentation from code span content. Lines break only
at whitespace outside spans; text after a span continues on the span's last
row. Trailing spaces before a line break inside a span are code content, not
a hard break. Block syntax, prefix and indentation checks still apply to
every physical row, and a moved span that would start a row with block
syntax, such as three backticks, prevents the wrap. A span containing a pipe
keeps its paragraph or item unchanged, because GitHub Flavored Markdown can
read its rows as a table. With C<reflow-list-items=false>, list rows joined by
a span are wrapped as one logical row; other rows keep their breaks.

Lists use a separate wrapping path. If a span crosses a parsed item boundary,
or unsupported syntax occurs outside the spans of an item, the whole group
stays intact. An item whose span rows have a different indentation than its
new continuation rows would get, for example after task-list alignment, or
whose wrap is otherwise unsafe, keeps its bytes while eligible siblings wrap.
The continuation-paragraph path described above does not wrap around
multiline spans.

An overlong row inside a span cannot be shortened. When a correction leaves
such a row, assessment reports all overlong rows of that paragraph or item as
unavailable, although C<tidy> still wraps the other rows.

Inconsistent continuation indentation, deeply indented content that may be
code, nested block syntax, HTML, and unsupported inline syntax such as
unmatched backticks, backslashes or tabs can prevent wrapping the whole group.
Retain a list group if repairing indentation would alter a Setext heading or
turn a standalone equals or dash row into a heading underline. Keep original
indentation inside verified multiline spans. The continuation-paragraph path
requires both parts to be free of verified multiline spans for indentation
repair. Blank lines and fence boundaries end a group. With
C<reflow-list-items=true>, trailing spaces indicating hard breaks also prevent
reflow. With reflow disabled, retain a list group when repairing and wrapping
it would remove an explicit hard break.

Preserve initial front matter and fenced code. HTML comments, processing
instructions, declarations, CDATA sections, and paired HTML tags protect
following groups through their closing marker; unmatched openers leave
following source protected. Decline a wrap if a new line would begin with
Markdown block syntax, such as a list marker or heading marker. The exception
is a number other than 1 that already starts a continuation line of the same
list item; it may start a line again.

Findings that remain after these exclusions have C<unavailable> correction
status with an explanation. Code, table, and heading applicability parameters
control checking; they do not enable wrapping of those constructs.

=head1 INTERNAL HELPERS

=head2 assess(document => $document, params => $params, config => $config)

Return original-snapshot findings with unavailable reasons for lines outside
the safe correction plan. Do not apply edits. CLI report-only assessment uses
this method to retain original coordinates even when other lines can wrap.

=head2 _indented_lines($document, $lines, $continuations)

Recognize literal indentation using preceding paragraph breaks and list
continuation widths. Return a hash of physical line numbers. Indented
paragraph continuations without a preceding break remain prose. List and
literal state reset when entering or leaving a blockquote depth.
An optional hash reference receives the enclosing list content indentation
for each physical line with active list context.

=head2 _reference_label($label)

Normalize reference-label case and whitespace for definition lookup.

=head2 _line_content($line)

Strip leading whitespace and an optional list marker for the single-word
and indivisible-content checks.

=head2 _indivisible_info($content, $references)

Return an informational message for a single intact code or link token.
An optional hash of reference definitions identifies reference-style links.

=head2 _bracket_atom($text)

Return a balanced bracket token with its optional parenthesized destination
or reference label. Preserve nested delimiters, escaped characters and spaces.
In list context, also return whether it has an inline destination and its
reference label, so literal bracket text does not acquire a link exemption.

=head2 _corrections(%args)

Return safe replacement spans against the supplied snapshot without editing
it. Share this plan between assessment and tidying.

=head2 _spans_between($spans, \$index, $from, $to)

Return the sorted spans overlapping the byte range. The referenced index only
moves forward across calls in document order.

=head2 _block_start($text)

Return whether a physical line starts with indentation or recognized Markdown
block syntax that prevents paragraph reflow.

=head2 _wrap_paragraph($bytes, $limit, $start, $spans)

Return reflowed UTF-8 bytes for an eligible content group, or C<undef> when its
syntax, terminators, or proposed line starts prevent safe wrapping. A blockquote
prefix or uniform leading spaces on the first line are repeated on every
wrapped line.
Optional C<$start> and C<$spans> give the group's byte offset and the verified
multiline span ranges inside it, in original document offsets.
Return the original bytes when an eligible paragraph already fits.

=head2 _protect_html($text, $state)

Update the supplied operation-local HTML state and return whether this line
belongs to a protected region. Retain state across blank-separated groups;
fenced-code lines must not be passed to this helper.

=head2 _list_words($text)

Return word/preceding-space pairs, treating matched code spans as indivisible
parts of words. Return C<undef> for unsupported inline syntax.

=head2 _wrap_list_text($text, $prefix, $indent, $limit, $ending, $span_texts)

Wrap one list text segment with separate initial and continuation prefixes.
Optional C<$span_texts> holds the span texts for the placeholders in C<$text>.
Return C<undef> when tokenization or a proposed line start is unsafe.

=head2 _wrap_list_item($item, $limit, $ending, $reflow, $long)

Return decoded text for an eligible item or C<undef> if wrapping is unsafe.
The C<$long> flag identifies an item with at least one overlong line.
A row may carry span texts for its placeholders as its fifth element.

=head2 _mask_spans($bytes, $start, $spans)

Replace each span range with a private-use placeholder and return the decoded
text with the decoded span texts in order. Return an empty list if the input
already contains the placeholder, or if a span is unsorted or lies outside the
unit starting at document offset C<$start>.

=head2 _pipe_in_span($bytes, $start, $spans)

Return the spans whose bytes contain a pipe. The list caller checks it after
the item's syntax checks, so other unsupported syntax still retains the whole
group; a paragraph is kept either way.

=head2 _unmask($text, $span_texts)

Replace placeholders in order, consuming the supplied span texts. Without span
texts, leave the text unchanged.

=head2 _overlong($text, $limit)

Return the physical lines of decoded text that exceed the limit.

=head2 _has_overlong_prose($text, $limit)

Test replacement lines for unresolved overlong prose. Ignore single words
and self-contained indivisible code or link tokens.

=head2 _fill($words, $prefix, $indent, $limit, $ending)

Fill word/gap pairs greedily into rows. A word containing line breaks counts
its first line toward the current row and continues the row after its last
line break. Return C<undef> when a moved word would start block syntax.

=head2 _spanned_rows($item, $item_bytes, $from, $spans)

Return the logical rows of a list item, joining physical rows that a span
connects. Each row keeps the prefix of its first physical row and the texts
of its masked spans.

=head2 _repair_list_indent($item, $next)

Return the indentation for a repaired continuation. Use the item's existing
valid width, a compatible width from the following sibling, or the column where
the item's text starts.

=head2 _adopt_sibling_indents($items)

Set the indentation for new lines of each item without a continuation line to
the one its siblings agree on, when it fits the item. Items keep their text
column when siblings disagree or have no continuation line.

=head2 _wrap_list($bytes, $limit, $reflow, $start, $spans, $coverage, $keep_lazy)

Wrap a list content group using the continuation indentation of the item or its
siblings, or the item's text column. Preserve physical line breaks unless
reflow is enabled. Return UTF-8 bytes, or C<undef> for unsupported groups.
Supply the group's starting byte offset and the verified multiline span
ranges that overlap it. A scalar reference receives an array reference of
claimed ranges in the original document when the plan tracks individual
items. With C<$keep_lazy>, a lazy continuation prevents list wrapping.

=head2 _wrap_spanned_item($item, $original, $from, $spans, $limit, $ending, $reflow, $long)

Wrap a list item containing verified multiline spans. Return an empty list when
its rows cannot be joined around the spans, or when unsupported syntax outside
the spans retains the whole group. Otherwise return the replacement bytes,
which are the original bytes when the item must be kept, and whether the
correction may be claimed.

=head2 _wrap_continuation_list($bytes, $limit, $reflow, $minimum, $start, $spans, $coverage)

Wrap an established list continuation paragraph followed by a less-indented
list item. Require the paragraph to start at the enclosing item's content
indentation C<$minimum>. Reuse paragraph and list safety checks and reject
mixed line endings across their boundary. A paragraph that already fits is
kept without inline checks. Return C<undef> when either segment
cannot be wrapped safely.
Use C<$start> for original offsets, and pass partial correction coverage
back through C<$coverage>. Verified multiline C<$spans> disable indentation
repair for this path.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
