package Markdown::Tidy::Role::Base;
use Moose::Role;
use namespace::autoclean;
use Carp qw(croak);
use Markdown::Tidy::Block;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Storable qw(dclone);
use Encode qw(encode);

sub _expanded {
    my ($raw) = @_;
    my $result = '';
    for my $c (split //, $raw) {
        $result .= $c eq "\t" ? ' ' x (4 - length($result) % 4) : $c;
    }
    return $result;
}

sub _continue {
    my ($text, $stack, $empty_items) = @_;
    my $matched = 0;
    for my $context (@$stack) {
        if ($context->{kind} eq 'blockquote') {
            last unless $text =~ s/\A {0,3}> ?//;
        }
        else {
            my $indent = $context->{indentation};
            last if $empty_items->{$context} && $text =~ /\A *\z/;
            if   ($text =~ /\A *\z/) {$text             =~ s/\A {0,$indent}//}
            else                     {last unless $text =~ s/\A {$indent}//}
        }
        ++$matched;
    }
    return ($text, $matched);
}

sub _open_containers {
    my ($text, $stack, $span, $paragraph, $empty_items) = @_;
    while (1) {
        last if _thematic_break($text);
        if ($text =~ s/\A( {0,3}> ?)//) {
            push @$stack,
                {kind => 'blockquote', opening_span => [@$span], continuation_prefix => $1};
            $paragraph = 0;
        }
        elsif ($text =~ /\A( {0,3})([-+*]|[0-9]{1,9}[.)]) *\z/) {
            last if $paragraph;
            my $width = length($1) + length($2) + 1;
            push @$stack,
                {
                kind                => 'list',
                opening_span        => [@$span],
                indentation         => $width,
                continuation_prefix => ' ' x $width
                };
            $empty_items->{$stack->[-1]} = 1;
            $text = '';
            last;
        }
        elsif ($text =~ /\A( {0,3})([-+*]|[0-9]{1,9}[.)])( +)(.*)\z/s) {
            my ($indent, $marker, $space, $rest) = ($1, $2, $3, $4);
            last if $paragraph && $marker =~ /\A([0-9]+)[.)]\z/ && 0 + $1 != 1;
            # Five or more spaces leave an indented-code payload after the
            # single space associated with the list marker.
            my $padding = length($space) <= 4 ? length($space) : 1;
            my $width   = length($indent) + length($marker) + $padding;
            push @$stack,
                {
                kind                => 'list',
                opening_span        => [@$span],
                indentation         => $width,
                continuation_prefix => ' ' x $width
                };
            $text      = substr($space, $padding) . $rest;
            $paragraph = 0;
        }
        else {last}
    }
    return ($text, $paragraph);
}

sub _thematic_break {
    $_[0] =~ /\A {0,3}(?:\*(?: *\*){2,}|-(?: *-){2,}|_(?: *_){2,}) *\z/;
}

sub _fence_opener {
    my ($text) = @_;
    return unless $text =~ /\A {0,3}(`{3,}|~{3,})(.*)\z/s;
    my ($run, $info) = ($1, $2);
    return if substr($run, 0, 1) eq '`' && $info =~ /`/;
    return ($run, $info);
}

# How the HTML block that starts at this line ends: 'blank' for a blank line,
# otherwise a pattern found in its last line. These are the seven kinds of
# CommonMark; the last one cannot interrupt a paragraph.
my $HTML_BLOCK_TAG = join '|', qw(address article aside base basefont blockquote body caption
    center col colgroup dd details dialog dir div dl dt fieldset figcaption figure footer form
    frame frameset h1 h2 h3 h4 h5 h6 head header hr html iframe legend li link main menu menuitem
    nav noframes ol optgroup option p param search section summary table tbody td tfoot th thead
    title tr track ul);
my $HTML_ATTRIBUTE = qr/ +[A-Za-z_:][A-Za-z0-9_.:-]*(?: *= *(?:[^ "'=<>`]+|'[^']*'|"[^"]*"))?/;

sub _html_block_end {
    my ($text, $paragraph) = @_;
    return unless $text =~ s/\A {0,3}(?=<)//;
    return qr{</(?:pre|script|style|textarea)>}i
        if $text =~ /\A<(?:pre|script|style|textarea)(?:[ >]|\z)/i;
    return qr/-->/    if $text =~ /\A<!--/;
    return qr/\?>/    if $text =~ /\A<\?/;
    return qr/\]\]>/  if $text =~ /\A<!\[CDATA\[/;
    return qr/>/      if $text =~ /\A<![A-Za-z]/;
    return 'blank'    if $text =~ m{\A</?(?:$HTML_BLOCK_TAG)(?: |/?>|\z)}i;
    return 'blank'    if !$paragraph
        && $text =~ m{\A<(?:[A-Za-z][A-Za-z0-9-]*$HTML_ATTRIBUTE* */?|/[A-Za-z][A-Za-z0-9-]* *)> *\z};
    return;
}

# Kind of a line outside fences and HTML blocks, from its text inside the
# containers and whether it continues a paragraph.
sub _line_kind {
    my ($text, $prior_paragraph, $paragraph) = @_;
    return 'blank'     if $text !~ /\S/;
    return 'underline' if $prior_paragraph && $text =~ /\A {0,3}(?:=+|-+) *\z/;
    return 'break'     if _thematic_break($text);
    return 'heading'   if $text =~ /\A {0,3}\#{1,6}(?: |\z)/;
    return 'code'      if !$prior_paragraph && $text =~ /\A {4}/;
    return $prior_paragraph && $paragraph ? 'continuation' : 'paragraph';
}

# $continuation is 'lazy' for a line without the prefixes of its containers,
# which cannot be a heading underline.
sub _paragraph_text {
    my ($text, $continuation) = @_;
    return 0 if !$continuation && $text =~ /\A {4}/;
    if ($continuation) {
        return $continuation eq 'lazy' && !_thematic_break($text) ? 1 : 0
            if $text =~ /\A {0,3}(?:=+|-+) *\z/;
        return 1 if $text =~ /\A {0,3}(?:[+*]|[0-9]{1,9}[.)]) *\z/;
        return 1 if $text =~ /\A {0,3}([0-9]{1,9})[.)] +\S/ && 0 + $1 != 1;
    }
    my ($fence) = _fence_opener($text);
    return
           length($text)
        && $text !~ /\A *\z/
        && !_thematic_break($text)
        && !defined($fence)
        && $text !~ /\A {0,3}(?:>|[-+*] +|[0-9]{1,9}[.)] +|\#{1,6}(?: |\z))/;
}

sub _finish_fence {
    my ($f, $end, $previous) = @_;
    $f->{content_span}[1]   = $end;
    $f->{closer_span}       = undef;
    $f->{implicit_end_byte} = $end;
    my ($terminator) = $previous =~ /(\r\n|\r|\n)\z/;
    $f->{closing_insertion} = {
        byte_offset      => $end,
        prefix_bytes     => join('', map {$_->{continuation_prefix}} @{$f->{container_context}}),
        terminator_bytes => $terminator // "\n",
        needs_leading_terminator => defined($terminator) ? 0 : 1,
    };
    $f->{unavailable_reason} = undef;
}

sub analyze {
    my ($self,  %args)     = @_;
    my ($bytes, $revision) = @args{qw(bytes revision)};
    Markdown::Tidy::Util::Bytes::valid_bytes($bytes);
    croak 'Invalid analysis revision' unless defined($revision) && $revision =~ /\A[0-9]+\z/;
    my $lines = Markdown::Tidy::Util::Bytes::lines($bytes);
    my ($begin, $finish) = map {
        my $v = $self->can($_) ? $self->$_ : $_ eq 'protect_start'
            ? '<!-- prettier-ignore-start -->' : '<!-- prettier-ignore-end -->';
        utf8::is_utf8($v) ? encode('UTF-8', $v) : $v;
    } qw(protect_start protect_end);
    my $fm_end = Markdown::Tidy::Util::Heading::front_matter_end_line($bytes);
    my (@protected, @protection_errors, $region, $depth);
    # Inline regions retain raw byte ranges across recognized paragraph
    # continuations. Standalone eligible lines get their own ranges.
    my (@offsets, @fences, @inline_regions, @stack, %empty_items);
    my ($offset, $active, $paragraph) = (0, undef, 0);
    # $html is the open HTML block: how it ends and its number of containers.
    my (@line_kinds, $html);
    for my $i (0 .. $#$lines) {
        # Front matter opens neither a container nor a paragraph of the body.
        if ($fm_end && $i == $fm_end && !$active) {
            (@stack, %empty_items) = ();
            ($paragraph, $html) = (0, undef);
        }
        push @offsets, $offset;
        my $end = $offset + length($lines->[$i]);
        (my $raw = $lines->[$i]) =~ s/(?:\r\n|\r|\n)\z//;
        my $kind = $raw =~ /\A {0,3}\Q$begin\E[ \t]*\z/ ? 'start'
            : $raw =~ /\A {0,3}\Q$finish\E[ \t]*\z/ ? 'end' : '';
        $kind = '' if $args{ignore_protection};
        if ($region) {
            $line_kinds[$i] = 'protected';
            if ($kind eq 'start') {
                ++$depth;
                push @protection_errors, {kind => 'nested-start', line => $i + 1};
            }
            elsif ($kind eq 'end' && --$depth == 0) {
                $region->{end_byte} = $end;
                $region->{last_line} = $i + 1;
                $region = undef;
            }
            $offset = $end;
            next;
        }
        my $text = _expanded($raw);
        my ($continued, $matched) = _continue($text, \@stack, \%empty_items);
        if ($active) {
            if ($matched == @stack) {
                $line_kinds[$i] = 'fence';
                my $marker = $active->{marker};
                my $min    = $active->{minimum_closing_length};
                if ($continued =~ /\A {0,3}\Q$marker\E{$min,}[ ]*\z/) {
                    $active->{content_span}[1]    = $offset;
                    $active->{closer_span}        = [$offset, $end];
                    $active->{implicit_end_byte}  = undef;
                    $active->{closing_insertion}  = undef;
                    $active->{unavailable_reason} = undef;
                    $active                       = undef;
                }
                $offset = $end;
                next;
            }
            _finish_fence($active, $offset, $lines->[$i - 1]);
            $active = undef;
        }
        my $html_ends;
        undef $html if $html && ($matched < $html->{depth}
            || $html->{end} eq 'blank' && $continued !~ /\S/);
        if ($html) {
            $line_kinds[$i] = 'html';
            $html_ends = $html->{end} ne 'blank' && $continued =~ $html->{end};
        }
        my $interrupts = !$html && defined _html_block_end($continued, 1);
        # Only a paragraph can continue lazily across missing container
        # prefixes. Literal fenced content always requires full continuation.
        # Outside its container, a line with any list marker starts an item.
        my $new_item =
               $matched < @stack
            && $continued =~ /\A {0,3}(?:[-+*]|[0-9]{1,9}[.)])(?: |\z)/;
        if ($matched < @stack && $paragraph && !$new_item && !$interrupts
            && !($kind && !$matched && $i + 1 > $fm_end) && _paragraph_text($continued, 'lazy')) {
            $line_kinds[$i] //= 'continuation';
            ($html, $paragraph) = (undef, 0) if $html_ends;
            if ($i + 1 > $fm_end) {
                if (@inline_regions && $inline_regions[-1][1] == $offset) {
                    $inline_regions[-1][1] = $end;
                }
                else {push @inline_regions, [$offset, $end]}
            }
            $offset = $end;
            next;
        }
        my $continuing_paragraph = $matched == @stack ? $paragraph : 0;
        delete $empty_items{$_} for splice @stack, $matched;
        if ($kind && !@stack && $i + 1 > $fm_end) {
            my $span = {start_byte => $offset, end_byte => $end,
                first_line => $i + 1, last_line => $i + 1, unterminated => 0};
            push @protected, $span;
            $line_kinds[$i] = 'protected';
            undef $html;
            if ($kind eq 'start') { $region = $span; $depth = 1 }
            else {push @protection_errors, {kind => 'stray-end', line => $i + 1}}
            $paragraph = 0;
            $offset = $end;
            next;
        }
        # A nonblank child line makes a formerly empty item nonempty. The
        # marker line itself already counted as its initial blank line.
        delete $empty_items{$_} for $continued =~ /\A *\z/ ? () : @stack;
        my $prior_paragraph;
        ($text, $prior_paragraph) = _open_containers($continued, \@stack, [$offset, $end],
            $continuing_paragraph, \%empty_items);
        $paragraph = _paragraph_text($text, $prior_paragraph) ? 1 : 0;
        my ($run, $info) = _fence_opener($text);
        if (defined $run) {
            $line_kinds[$i] = 'fence';
            undef $html if $html && $html->{end} eq 'blank';
            $active = {
                revision               => 0 + $revision,
                opener_span            => [$offset, $end],
                opener_line            => $i + 1,
                marker                 => substr($run, 0, 1),
                minimum_closing_length => length($run),
                content_span           => [$end, undef],
                container_context      => dclone(\@stack)
            };
            push @fences, $active;
        }
        elsif ($i + 1 > $fm_end && $text =~ /\S/) {
            if ($paragraph && $prior_paragraph && @inline_regions && $inline_regions[-1][1] == $offset) {
                $inline_regions[-1][1] = $end;
            }
            else {push @inline_regions, [$offset, $end]}
        }
        if (!$html && !defined($run)
            && defined(my $html_end = _html_block_end($text, $prior_paragraph))) {
            $html = {end => $html_end, depth => scalar @stack};
            $line_kinds[$i] = 'html';
            $html_ends = $html_end ne 'blank' && $text =~ $html_end;
        }
        $line_kinds[$i] //= _line_kind($text, $prior_paragraph, $paragraph);
        ($html, $paragraph) = (undef, 0) if $html_ends;
        $offset = $end;
    }
    push @offsets, $offset;
    if ($region) {
        $region->{end_byte} = $offset;
        $region->{last_line} = scalar @$lines;
        $region->{unterminated} = 1;
        push @protection_errors, {kind => 'unterminated', line => $region->{first_line}};
    }
    _finish_fence($active, $offset, $lines->[-1]) if $active;
    my $snapshot_facts = {
        source_ref => \$bytes,
        line_at    => {map {$offsets[$_] => $_ + 1} 0 .. $#offsets}
    };
    my %starts = map {$_->{opener_span}[0] => $_} @fences;
    my %protected_starts = map {$_->{start_byte} => $_} @protected;
    my @blocks;
    my $i = 0;
    while ($i < @$lines) {
        my $first = $i;
        my $start = $offsets[$i];
        if (my $p = $protected_starts{$start}) {
            ++$i while $i < @$lines && $offsets[$i] < $p->{end_byte};
        }
        elsif (my $f = $starts{$start}) {
            my $end = $f->{closer_span} ? $f->{closer_span}[1] : $f->{implicit_end_byte};
            ++$i while $i < @$lines && $offsets[$i] < $end;
        }
        elsif ($lines->[$i] =~ /\A(?:\r\n|\r|\n)\z/) {++$i}
        else {
            ++$i;
            ++$i
                while $i < @$lines
                && !exists($starts{$offsets[$i]})
                && !exists($protected_starts{$offsets[$i]})
                && $lines->[$i] !~ /\A(?:\r\n|\r|\n)\z/;
        }
        my $end = $offsets[$i];
        croak 'Internal Base span inconsistency; analysis aborted' unless $end > $start;
        push @blocks,
            Markdown::Tidy::Block->_from_analysis(
            snapshot_facts => $snapshot_facts,
            revision       => $revision,
            start_byte     => $start,
            end_byte       => $end,
            first_line     => $first + 1,
            fences         => exists($starts{$start}) ? [$starts{$start}] : []
            );
    }
    croak 'Internal Base coverage inconsistency; analysis aborted'
        unless join('', map {$_->bytes} @blocks) eq $bytes;
    return {blocks => \@blocks, fences => \@fences, inline_regions => \@inline_regions,
        line_kinds => \@line_kinds,
        protected_ranges => \@protected, protection_errors => \@protection_errors};
}
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Role::Base - shared block analysis for Markdown rules

=head1 DESCRIPTION

L<Markdown::Tidy::Document> composes this role for shared block facts. The
engine runs Base
as mandatory preflight for each source revision before any rule, even when
consuming rules are disabled. MD302 validates UTF-8 first; invalid bytes never
reach Base. This role neither participates in rule discovery nor has a policy.

Document owns original/current bytes, revision, and edit history. Base owns
lossless block grouping and the fence/container boundaries needed by rules.
Rules recognize other relevant syntax themselves. Base does not build a
whole-document AST or a syntax-class hierarchy.

Base scans protection markers alongside container/fence boundaries and returns
C<protected_ranges> and C<protection_errors> with its views. Each region forms
one opaque block, so its payload cannot open fences or continue containers in
the surrounding document. Marker matching and precedence are specified in
L<Markdown::Tidy/PROTECTED REGIONS>; metadata fields are specified in
L<Markdown::Tidy::Document/protected_ranges, protection_errors>.

=head1 METHODS

=head2 analyze(bytes => $bytes, revision => $revision)

Analyze a snapshot of valid UTF-8 bytes and return its views as a hash reference
of array references:

=over 4

=item blocks

L<Markdown::Tidy::Block> objects that cover the snapshot in source order.

=item fences

Fence metadata; see L</FENCE METADATA>.

=item inline_regions

Half-open byte ranges for inline code scanning; see
L</PHYSICAL LINES AND BLOCKS>.

=item line_kinds

One kind per physical line; see L<Markdown::Tidy::Document/line_kind($line)>.

=item protected_ranges, protection_errors

Protection metadata; see
L<Markdown::Tidy::Document/protected_ranges, protection_errors>.

=back

The method analyzes the bytes it is given and changes neither the document nor
its stored views. It croaks if the bytes are not valid UTF-8 or the revision is
not a nonnegative integer. The views are not defensive copies. Rules read them
through the L<Markdown::Tidy::Document> accessors instead of calling C<analyze>.

The internal C<ignore_protection> argument treats protection markers as ordinary
text. It supports anchor extraction inside one bounded region and does not
disable the edit guard.

=head1 PHYSICAL LINES AND BLOCKS

Internal helpers C<_expanded>,
C<_continue>, and C<_open_containers> recognize indentation and continuation;
C<_thematic_break>, C<_fence_opener> and C<_paragraph_text> distinguish paragraph
continuation from new blocks. C<_open_containers> returns the remaining text
and whether the prior paragraph continues in the same container context.
C<_finish_fence> records implicit closure and insertion context.
C<_html_block_end> recognizes the start of an HTML block, and C<_line_kind>
names the kind of any other line. Neither changes which fences are recognized:
a fence inside an HTML block is still a fence.
These helpers never change the original source bytes.

The internal C<inline_regions> view records half-open byte ranges for
inline code scanning. A recognized paragraph can span multiple physical
lines, including lazy continuations and indented continuations. An indented
line starting outside a paragraph is a separate region. Initial YAML front
matter, fences, and protected source are excluded.

Input is one validated UTF-8 byte snapshot and its revision. A physical line
includes its exact LF, CRLF, CR, or missing EOF terminator. Its stored form is
a raw byte string in a Block's C<lines> array reference, not a per-line record.
An empty line has zero content bytes; whitespace-only lines are not empty for
the provisional split. No synthetic line follows a final terminator, and an
empty document contains no physical lines.

Base groups content into ordered content Blocks and separator Blocks.
Both are L<Markdown::Tidy::Block> instances. Each separator
covers exactly one empty physical line, retaining its exact terminator.
Repeated, leading, and trailing separators remain distinct. The ordered spans
are contiguous and nonoverlapping, covering the snapshot exactly once.
Concatenating Block bytes roundtrips the complete source byte for byte.

Each recognized fence forms one Block, including its empty lines. Other
content blocks end at empty lines or fence boundaries. Grouping never changes
source bytes or collapses blank lines.

Blocks bind source snapshot, revision, and span. Splitting or merging views
retains that context and does not advance revision. After each byte-changing
individual edit, Document rebuilds Base views synchronously. Never apply an
old Block's offsets to a new revision. Traverse neighbours through Document's
ordered C<blocks> array rather than a mandatory navigation class.

=head1 RECOGNIZED BOUNDARIES

Base recognizes fenced code blocks and list or blockquote
container boundaries needed to determine their extent. It uses CommonMark 0.31.2
opening and closing conditions: marker type, run length, indentation, and
permitted closing-line trailing whitespace. Container continuation and
termination determine whether an unclosed fence ends at its containing block
boundary or document EOF. Blank lines and heading-like content alone never
close a fence; a short or different-marker candidate remains literal content.

This boundary contract is not a full Markdown parser. Other block and inline
syntax stays text to Base and may be recognized by a rule. A malformed
candidate does not automatically become a recognized construct or a fatal
failure. Each rule applies its own exclusion policy to the shared context facts.

=head1 FENCE METADATA

Document's C<fences> returns an ordered defensive array reference of metadata
hash references. Block's C<fences> returns entries whose opener is in that
Block. All byte spans below are two-element C<[$start_byte, $end_byte]> arrays
in the named snapshot; all arrays and nested metadata returned to callers
are defensive copies. No fence or container class is required.

=over 4

=item revision, opener_span, opener_line

The snapshot revision, complete opening physical-line span, and its one-based
physical line number. The opener remains available for MD301 diagnostics.

=item marker, minimum_closing_length, content_span

The backtick or tilde marker, opening marker run length, and source range after
the opener through the start of the closer or implicit boundary. Content bytes
retain container prefixes and terminators; this span is not decoded code text.

=item closer_span, implicit_end_byte

An explicit closing physical-line span and C<undef> implicit end, or C<undef>
closer and a byte offset at the containing block boundary or EOF. A missing
closer is analyzable Markdown and does not invalidate the boundary metadata.

=item container_context

An ordered outer-to-inner array of recognized list/blockquote context facts,
including each container's kind, opening source span, and required continuation
prefix or indentation. Preserve raw source context rather than reconstructing
the surrounding Markdown from normalized syntax.

=item closing_insertion

For implicit closure, either C<undef> when safe placement is unavailable, or a
hash with C<byte_offset>, C<prefix_bytes>, and C<terminator_bytes>. The offset
is the verified insertion boundary; the prefix preserves the surrounding
container. The terminator is the immediately preceding physical line's
terminator, or LF when no existing terminator is available. Capture whether a
line break is needed before the marker as C<needs_leading_terminator>. For an
explicit closer, this field is C<undef>.

=item unavailable_reason

A readable reason when implicit termination is known but safe closing-marker
placement cannot be established. A valid implicit end alone does not prove
that inserting a closer preserves a list or blockquote. MD301 uses this reason
to report an unavailable fix rather than guessing placement.

=back

Fence metadata supplies missing-closing context without prescribing MD301's
replacement bytes. The rule creates its own attributed Edit against the
current revision and rechecks after Document applies it.

=head1 ERRORS AND REVISIONS

If a recognized boundary or source span cannot be determined reliably,
C<croak> with the cause and available source location. Identify an
implementation limitation rather than rejecting the Markdown. Never return
partial blocks. Missing closers and unknown syntax are not such failures.
The engine aborts the operation, rolls Document back to original bytes and
revision 0, clears tentative history, and returns no partial Result.

Base neither mutates source bytes nor normalizes whitespace or line endings.
After every byte-changing edit, all Base views must be refreshed before the
next edit or view read. Grouping-only changes keep the same revision and do
not enter the edit log. See L<Markdown::Tidy::Document/apply_edit($edit)>.

=head1 SEE ALSO

L<Markdown::Tidy::Document>, L<Markdown::Tidy::Block>,
L<Markdown::Tidy::Rule::MD301>, L<Markdown::Tidy::Rule::MD302>,
L<Markdown::Tidy::Edit>, L<Markdown::Tidy::Edits>

=cut
