package Markdown::Tidy::Rule::MD306;
use Moose;
use namespace::autoclean;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::JSON;
use Markdown::Tidy::Util::YAML;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD306',
        description           => 'Invalid JSON or YAML fenced code',
        implementation_status => 'ready',
        default_policy        => 'off',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {
            'languages' => {
                type    => 'languages',
                default => ['json', 'yaml'],
                values  => ['json', 'yaml'],
            },
        },
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $params = $args{params} // {};
    my $langs  = $params->{languages} // ['json', 'yaml'];

    for my $l (@$langs) {
        if ($l ne 'json' && $l ne 'yaml') {
            croak "Unsupported language in parameters: $l";
        }
    }
    my %selected_langs = map { $_ => 1 } @$langs;

    my @diagnostics;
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

        my $lang_label = lc($first_word);
        my $target_lang;
        if ($lang_label eq 'json') {
            $target_lang = 'json';
        }
        elsif ($lang_label eq 'yaml' || $lang_label eq 'yml') {
            $target_lang = 'yaml';
        }
        else {
            next;
        }

        next unless $selected_langs{$target_lang};

        # Check content span
        my $content_bytes = '';
        if (defined $f->{content_span} && defined $f->{content_span}[1] && $f->{content_span}[1] > $f->{content_span}[0]) {
            $content_bytes = substr(
                $doc->bytes,
                $f->{content_span}[0],
                $f->{content_span}[1] - $f->{content_span}[0]
            );
        }

        my $msg = ($target_lang eq 'json')
            ? 'Invalid JSON fenced code.'
            : 'Invalid YAML fenced code.';

        if ($content_bytes =~ /\A\s*\z/) {
            push @diagnostics, {
                rule       => 'MD306',
                line       => $f->{opener_line},
                column     => 1,
                policy     => $self->default_policy,
                message    => $msg,
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
            next;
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

        if ($target_lang eq 'json') {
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

                push @diagnostics, {
                    rule       => 'MD306',
                    line       => $loc->{line},
                    column     => $loc->{col},
                    policy     => $self->default_policy,
                    message    => 'Invalid JSON fenced code.',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }
        elsif ($target_lang eq 'yaml') {
            my ($data, $error) = Markdown::Tidy::Util::YAML::decode_strict($content_text);
            if ($error) {
                my $err_line_offset = ($error->{line} // 1) - 1;
                my $err_col = $error->{column} // 1;
                my $doc_line = $f->{opener_line} + 1 + $err_line_offset;

                push @diagnostics, {
                    rule       => 'MD306',
                    line       => $doc_line,
                    column     => $err_col,
                    policy     => $self->default_policy,
                    message    => 'Invalid YAML fenced code.',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }
    }

    @diagnostics = sort {
        ($a->{line} // 0) <=> ($b->{line} // 0)
        || ($a->{column} // 0) <=> ($b->{column} // 0)
    } @diagnostics;

    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Invalid code cannot be repaired safely.',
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

Markdown::Tidy::Rule::MD306 - Invalid JSON or YAML fenced code

=head1 SYNOPSIS

Validate JSON and YAML fences:

    mdtidy --noprofile --all=off --MD306=error \
        --MD306-languages=json,yaml file.md

Rule API:

    my $findings = $rule->check(
        document => $document,
        params   => { languages => ['json', 'yaml'] },
    );

=head1 DESCRIPTION

Validate code in recognized JSON and YAML fences without changing it. The
default policy is C<off>. The C<languages> parameter defaults to C<json,yaml>;
an empty list selects no language. Policy and language selection are independent:
changing one does not change the other. C<yaml> and C<yml> info-string labels
select the same YAML language. C<json> selects JSON; labels are matched
ASCII case-insensitively. Other labels, including C<jsonc>, are ignored.

Use the first whitespace-delimited word of the fence info string. Later words
and attributes do not change language selection. Inspect only recognized
fenced code blocks; indented code, inline code, prose, and front matter are
outside this rule. A literal fence-looking line inside another fence is content,
not a second opener.

=head1 EXTRACTION AND VALIDATION

Fence boundaries come from L<Markdown::Tidy::Document/fences>. The rule
validates the raw content range from the current revision, without removing
container prefixes or opener indentation. Language selection recognizes an
opener with at most three leading spaces before its backticks or tildes;
container-prefixed openers are not selected by this rule. An implicitly closed
fence is validated through its recorded boundary; MD301 separately reports
the missing closer. Empty or whitespace-only content is invalid for both languages.

JSON validation uses L<Markdown::Tidy::Util::JSON>, backed by L<JSON::PP>,
and requires exactly one strict JSON value. Comments, trailing commas, non-JSON
constants, duplicate object keys, and trailing non-whitespace content are
rejected. MD307 formats source tokens rather than re-encoding decoded numbers
or strings.

YAML validation uses L<Markdown::Tidy::Util::YAML>, backed by L<YAML::PP>.
Malformed YAML, explicit tags, anchors, aliases, duplicate mapping keys, and
multiple documents are rejected. Fenced YAML may have a scalar, sequence, or
mapping root; MD304 separately requires a mapping for front matter.

=head1 METHODS AND DIAGNOSTICS

=head2 check(document => $document, params => $params)

Returns one diagnostic per invalid selected fence, in source order, with the
message C<Invalid JSON fenced code.> or C<Invalid YAML fenced code.>
An empty payload is located at the opener. For JSON, a usable parser character
offset is mapped to its physical line and character column; otherwise the
first content character is used. YAML locations use the parser's line and
column, offset by the opening fence line. Parser details do not change the
diagnostic message. Unsupported language values are configuration errors.

=head2 tidy(document => $document, params => $params)

Returns the same findings with C<unavailable> correction status, the explanation
C<Invalid code cannot be repaired safely.>, and a C<continue> scheduler action.
The document remains unchanged. MD307 independently validates selected JSON
before formatting, even when MD306 is C<off>.

=head1 SEE ALSO

L<Markdown::Tidy::Rule::MD307>, L<Markdown::Tidy::Rule::MD304>,
L<Markdown::Tidy::Document>, L<Markdown::Tidy::Config>

=cut
