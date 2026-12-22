package Markdown::Tidy::Rule::MD307;
use Moose;
use namespace::autoclean;
use Carp qw(croak);
use Encode qw(decode encode FB_CROAK);
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::JSON;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD307',
        description           => 'Format valid JSON fenced code',
        implementation_status => 'ready',
        default_policy        => 'off',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {
            'languages' => {
                type    => 'languages',
                default => ['json'],
                values  => ['json'],
            },
        },
    };
}

sub _detect_eol {
    my ($text, $opener_text) = @_;
    if ($text =~ /(\r\n|\r|\n)/) {
        return $1;
    }
    if (defined $opener_text && $opener_text =~ /(\r\n|\r|\n)/) {
        return $1;
    }
    return "\n";
}

sub _format_json {
    my ($text, $eol) = @_;
    $eol //= "\n";

    my @tokens;
    while ($text =~ /\G\s*(?:
        ([\{\}\[\],:]) |
        ("(?:\\.|[^"\\])*") |
        (true|false|null) |
        (-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)
    )/xgc) {
        push @tokens, $1 // $2 // $3 // $4;
    }

    my $pos = 0;
    my $format_val;
    $format_val = sub {
        my ($indent) = @_;
        return '' if $pos >= @tokens;
        my $tok = $tokens[$pos++];
        if ($tok eq '{') {
            if ($pos < @tokens && $tokens[$pos] eq '}') {
                $pos++;
                return '{}';
            }
            my $res = '{' . $eol;
            my $inner = $indent + 2;
            while ($pos < @tokens) {
                my $key = $tokens[$pos++];
                my $colon = $tokens[$pos++];
                my $val = $format_val->($inner);
                $res .= (' ' x $inner) . $key . ': ' . $val;
                if ($pos < @tokens && $tokens[$pos] eq ',') {
                    $pos++;
                    $res .= ',' . $eol;
                }
                elsif ($pos < @tokens && $tokens[$pos] eq '}') {
                    $pos++;
                    $res .= $eol . (' ' x $indent) . '}';
                    last;
                }
            }
            return $res;
        }
        elsif ($tok eq '[') {
            if ($pos < @tokens && $tokens[$pos] eq ']') {
                $pos++;
                return '[]';
            }
            my $res = '[' . $eol;
            my $inner = $indent + 2;
            while ($pos < @tokens) {
                my $val = $format_val->($inner);
                $res .= (' ' x $inner) . $val;
                if ($pos < @tokens && $tokens[$pos] eq ',') {
                    $pos++;
                    $res .= ',' . $eol;
                }
                elsif ($pos < @tokens && $tokens[$pos] eq ']') {
                    $pos++;
                    $res .= $eol . (' ' x $indent) . ']';
                    last;
                }
            }
            return $res;
        }
        else {
            return $tok;
        }
    };

    my $formatted = $format_val->(0);
    if ($text =~ /(?:\r\n|\r|\n)\z/) {
        $formatted .= $eol;
    }
    return $formatted;
}

sub _inspect_fences {
    my ($self, $doc, $params) = @_;
    my $langs = $params->{languages} // ['json'];
    for my $l (@$langs) {
        if ($l ne 'json') {
            croak "Unsupported language in parameters: $l";
        }
    }
    return () unless @$langs;

    my @items;
    my $fences = $doc->fences;

    for my $f (@$fences) {
        my $opener_bytes = substr(
            $doc->bytes,
            $f->{opener_span}[0],
            $f->{opener_span}[1] - $f->{opener_span}[0]
        );
        my $copy = $opener_bytes;
        my $opener_text = eval { decode('UTF-8', $copy, FB_CROAK) } // $opener_bytes;

        my ($info) = ($opener_text =~ /\A {0,3}[\`~]{3,}[ \t]*(.*?)[ \t]*\r?\n?\z/s);
        next unless defined $info;
        my ($first_word) = ($info =~ /\A(\S+)/);
        next unless defined $first_word && length($first_word);
        next unless lc($first_word) eq 'json';

        my $content_bytes = '';
        if (defined $f->{content_span} && defined $f->{content_span}[1] && $f->{content_span}[1] > $f->{content_span}[0]) {
            $content_bytes = substr(
                $doc->bytes,
                $f->{content_span}[0],
                $f->{content_span}[1] - $f->{content_span}[0]
            );
        }

        my $c_copy = $content_bytes;
        my $content_text = eval { decode('UTF-8', $c_copy, FB_CROAK) } // $content_bytes;

        # Build character-to-(line, col) map
        my @char_map;
        my $cur_line = $f->{opener_line} + 1;
        my $cur_col = 1;
        for (my $ci = 0; $ci < length($content_text); $ci++) {
            my $ch = substr($content_text, $ci, 1);
            $char_map[$ci] = { line => $cur_line, col => $cur_col };
            if ($ch eq "\n") {
                $cur_line++;
                $cur_col = 1;
            }
            elsif ($ch eq "\r") {
                if ($ci + 1 < length($content_text) && substr($content_text, $ci + 1, 1) eq "\n") {
                    $cur_col++;
                }
                else {
                    $cur_line++;
                    $cur_col = 1;
                }
            }
            else {
                $cur_col++;
            }
        }

        if ($content_bytes =~ /\A\s*\z/) {
            push @items, {
                fence        => $f,
                is_invalid   => 1,
                line         => $f->{opener_line},
                column       => 1,
                content_text => $content_text,
            };
            next;
        }

        my $ok = eval {
            Markdown::Tidy::Util::JSON::decode_strict($content_text);
            1;
        };
        if (!$ok) {
            my $err = $@;
            my ($char_offset) = ($err =~ /character offset ([0-9]+)/);
            my $loc = defined $char_offset && $char_offset < @char_map
                ? $char_map[$char_offset]
                : ($char_map[0] // { line => $f->{opener_line} + 1, col => 1 });

            push @items, {
                fence        => $f,
                is_invalid   => 1,
                line         => $loc->{line},
                column       => $loc->{col},
                content_text => $content_text,
            };
            next;
        }

        my $eol = _detect_eol($content_text, $opener_text);
        my $formatted = _format_json($content_text, $eol);

        push @items, {
            fence          => $f,
            is_invalid     => 0,
            content_text   => $content_text,
            formatted_text => $formatted,
            needs_format   => ($formatted ne $content_text),
            eol            => $eol,
        };
    }

    return @items;
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $params = $args{params} // {};

    my @items = $self->_inspect_fences($doc, $params);
    my @diagnostics;

    for my $it (@items) {
        if ($it->{is_invalid}) {
            push @diagnostics, {
                rule       => 'MD307',
                line       => $it->{line},
                column     => $it->{column},
                policy     => $self->default_policy,
                message    => 'Invalid JSON fenced code; formatting unavailable.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
        elsif ($it->{needs_format}) {
            push @diagnostics, {
                rule       => 'MD307',
                line       => $it->{fence}{opener_line} + 1,
                column     => 1,
                policy     => $self->default_policy,
                message    => 'JSON fenced code is not formatted.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    }

    @diagnostics = sort {
        ($a->{line} // 0) <=> ($b->{line} // 0)
        || ($a->{column} // 0) <=> ($b->{column} // 0)
    } @diagnostics;

    return \@diagnostics;
}

sub assess {
    my ($self, %args) = @_;
    my %reasons;
    for my $it ($self->_inspect_fences($args{document}, $args{params} // {})) {
        if ($it->{is_invalid}) {
            $reasons{$it->{line}}{$it->{column}} = 'Invalid JSON cannot be formatted safely.';
        }
        elsif ($it->{needs_format}) {
            my $f = $it->{fence};
            $reasons{$f->{opener_line} + 1}{1} = 'Fence context cannot be preserved safely.'
                if defined($f->{implicit_end_byte}) || @{$f->{container_context} // []};
        }
    }
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        my $reason = $reasons{$d->{line}}{$d->{column}};
        $d->{correction} = {status => 'unavailable', message => $reason} if defined $reason;
    }
    return {diagnostics => $diagnostics};
}

sub tidy {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $params = $args{params} // {};

    my @items = $self->_inspect_fences($doc, $params);
    my @diagnostics;

    for my $it (@items) {
        if ($it->{is_invalid}) {
            push @diagnostics, {
                rule       => 'MD307',
                line       => $it->{line},
                column     => $it->{column},
                policy     => $self->default_policy,
                message    => 'Invalid JSON fenced code; formatting unavailable.',
                correction => {
                    status  => 'unavailable',
                    message => 'Invalid JSON cannot be formatted safely.',
                },
            };
        }
        elsif ($it->{needs_format}) {
            my $f = $it->{fence};
            # Check safety
            my $unsafe = 0;
            if (defined $f->{implicit_end_byte} || (defined $f->{container_context} && @{$f->{container_context}})) {
                $unsafe = 1;
            }

            if ($unsafe) {
                push @diagnostics, {
                    rule       => 'MD307',
                    line       => $f->{opener_line} + 1,
                    column     => 1,
                    policy     => $self->default_policy,
                    message    => 'JSON fenced code is not formatted.',
                    correction => {
                        status  => 'unavailable',
                        message => 'Fence context cannot be preserved safely.',
                    },
                };
            }
            else {
                my $replacement = encode('UTF-8', $it->{formatted_text});
                my $content_line = $f->{opener_line} + 1;
                my $edit = Markdown::Tidy::Edit->new(
                    rule_id     => 'MD307',
                    revision    => $doc->revision,
                    start_byte  => $f->{content_span}[0],
                    end_byte    => $f->{content_span}[1],
                    replacement => $replacement,
                    reason      => "Formatted JSON fenced code on current line $content_line.",
                );
                next unless $doc->can_edit($edit);
                $doc->apply_edit($edit);
                return {
                    action      => 'rerun-self',
                    diagnostics => [],
                };
            }
        }
    }

    return {
        action      => 'continue',
        diagnostics => \@diagnostics,
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD307 - Format valid JSON fenced code

=head1 SYNOPSIS

Format JSON fences in place:

    mdtidy --noprofile --all=off --MD307=fix \
        --MD307-languages=json --inplace file.md

Rule API:

    my $result = $rule->tidy(
        document => $document,
        params   => { languages => ['json'] },
    );

=head1 DESCRIPTION

Format selected JSON fences after validating their current payloads.
The default policy is C<off>. C<languages> defaults to C<json>; an empty list
selects no language, and values other than C<json> are unsupported. Policy and
language selection are independent of MD306.

Fence selection and strict JSON validation follow the same approach as MD306,
including duplicate-key rejection and parser-position mapping. Invalid JSON
produces C<Invalid JSON fenced code; formatting unavailable.> and is left
unchanged. Other selected fences can still be formatted.

=head1 JSON FORMAT

Only whitespace outside JSON scalar tokens changes. Object member order,
number spelling, string tokens, and escapes are preserved. Formatting uses
two ASCII spaces per nesting level, one space after each colon, no space
before commas or colons, and one item or member per line in nonempty arrays
and objects. Empty arrays and objects remain C<[]> and C<{}>. Scalar values
stay on their containing line.

Only the fence's content range is replaced. Opening and closing markers,
info strings, and surrounding Markdown retain their bytes. The payload keeps
its final-terminator presence. Inserted line endings use the first LF, CRLF,
or CR terminator found in the payload, then the opener's terminator if the
payload has none, then LF. Mixed payload terminators are normalized to the
first encountered kind within the replacement range.

Implicitly closed fences and fences with recorded container context cannot
be corrected. They retain a formatting finding with the explanation
C<Fence context cannot be preserved safely.> No container prefixes are
reconstructed. MD047 separately controls document-wide line-ending normalization.

=head1 METHODS AND DIAGNOSTICS

=head2 check(document => $document, params => $params)

Validates selected fences without editing. Invalid JSON is reported at the
parser location when usable, or the first content character; an empty payload
is reported at the opener. Valid code that differs from the formatted form
produces C<JSON fenced code is not formatted.> on the first content line at
column 1. Already formatted code produces no finding.

=head2 assess(document => $document, params => $params)

Return original-snapshot diagnostics with unavailable reasons for invalid JSON
or unsafe fence contexts. Do not apply edits; report-only CLI assessment uses
these locations even when an earlier fence could be reformatted.

=head2 tidy(document => $document, params => $params)

For valid code needing formatting in a supported context, applies one
content-only L<Markdown::Tidy::Edit> against the current document revision.
The edit reason is C<Formatted JSON fenced code on current line N.>, where
C<N> is the first content line. The result contains empty diagnostics and a
C<rerun-self> action so the engine reacquires fence spans before continuing.

When no edit is applied, returns current findings with a C<continue> action.
Invalid JSON has C<unavailable> correction status and the explanation
C<Invalid JSON cannot be formatted safely.> Unsupported contexts retain the
context-preservation explanation above. A prior C<check> call is unnecessary;
the engine calls C<tidy> only under C<fix>. Unsupported language values are
configuration errors.

=head1 SEE ALSO

L<Markdown::Tidy::Rule::MD306>, L<Markdown::Tidy::Rule::MD047>,
L<Markdown::Tidy::Document>, L<Markdown::Tidy::Config>,
L<Markdown::Tidy::Rules>

=cut
