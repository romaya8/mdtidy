package Markdown::Tidy::Rule::MD304;
use Moose;
use namespace::autoclean;
use B;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use Path::Tiny qw(path);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::YAML;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD304',
        description           => 'Invalid YAML front matter or skill metadata',
        implementation_status => 'ready',
        default_policy        => 'off',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {
            'schema' => {
                type    => 'enum',
                default => 'yaml',
                values  => ['yaml', 'skill'],
            },
        },
    };
}

sub _is_yaml_string {
    my ($val) = @_;
    return 0 unless defined $val;
    return 0 if ref $val;
    my $b     = B::svref_2object(\$val);
    my $flags = $b->FLAGS;
    return 0 if $flags & (B::SVf_IOK | B::SVf_NOK);
    return 1 if $flags & B::SVf_POK;
    return 0;
}

sub check {
    my ($self, %args) = @_;
    my $doc    = $args{document};
    my $params = $args{params} // {};
    my $schema = $params->{schema} // 'yaml';

    if ($schema ne 'yaml' && $schema ne 'skill') {
        croak "Unsupported schema: $schema";
    }

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;

    my sub _add_diag {
        my ($line, $col, $msg) = @_;
        push @diagnostics, {
            rule       => 'MD304',
            line       => $line,
            column     => $col,
            policy     => $self->default_policy,
            message    => 'Invalid YAML front matter or skill metadata',
            correction => {
                status  => 'not-requested',
                message => undef,
            },
        };
    }

    # Check opening and closing delimiters
    my $closing_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);
    if (!$closing_line) {
        _add_diag(1, 1);
        return \@diagnostics;
    }
    my $closing_line_idx = $closing_line - 1;

    # Extract front-matter lines
    my @fm_raw_lines = @{$lines}[1 .. $closing_line_idx - 1];
    my $raw_yaml = join('', @fm_raw_lines);

    my $yaml_text = eval { decode('UTF-8', $raw_yaml, FB_CROAK) } // $raw_yaml;

    if ($yaml_text =~ /\A\s*\z/) {
        _add_diag(1, 1);
        return \@diagnostics;
    }

    my ($data, $error) = Markdown::Tidy::Util::YAML::decode_strict($yaml_text);
    if ($error) {
        _add_diag(($error->{line} // 1) + 1, $error->{column} // 1);
        return \@diagnostics;
    }

    if (ref($data) ne 'HASH') {
        _add_diag(2, 1);
        return \@diagnostics;
    }

    if ($schema eq 'yaml') {
        return \@diagnostics;
    }

    # Skill schema validation
    my $find_key_pos = sub {
        my ($target_key) = @_;
        return (1, 1) unless defined $target_key;
        for (my $i = 0; $i < @fm_raw_lines; $i++) {
            my $line_no = $i + 2;
            my $line_str = eval { decode('UTF-8', $fm_raw_lines[$i], FB_CROAK) } // $fm_raw_lines[$i];
            if ($line_str =~ /^(\s*\Q$target_key\E\s*:)/) {
                my $col = index($line_str, $target_key) + 1;
                return ($line_no, $col);
            }
        }
        return (1, 1);
    };

    my %known_keys = (name => 1, description => 1);

    # Missing keys
    if (!exists $data->{name}) {
        _add_diag(1, 1);
    }
    if (!exists $data->{description}) {
        _add_diag(1, 1);
    }

    # Unexpected keys
    for my $key (sort keys %$data) {
        if (!$known_keys{$key}) {
            my ($k_line, $k_col) = $find_key_pos->($key);
            _add_diag($k_line, $k_col);
        }
    }

    # Validate name
    if (exists $data->{name}) {
        my ($n_line, $n_col) = $find_key_pos->('name');
        if (!_is_yaml_string($data->{name})) {
            _add_diag($n_line, $n_col);
        }
        else {
            my $name = $data->{name};
            my $char_len = length($name);
            if ($char_len < 1 || $char_len > 64) {
                _add_diag($n_line, $n_col);
            }
            if ($name !~ /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/) {
                _add_diag($n_line, $n_col);
            }
            if (!defined $doc->source_dir) {
                _add_diag(1, 1);
            }
            else {
                my $expected = path($doc->source_dir)->basename;
                if ($name ne $expected) {
                    _add_diag($n_line, $n_col);
                }
            }
        }
    }

    # Validate description
    if (exists $data->{description}) {
        my ($d_line, $d_col) = $find_key_pos->('description');
        if (!_is_yaml_string($data->{description})) {
            _add_diag($d_line, $d_col);
        }
        else {
            my $desc = $data->{description};
            my $char_len = length($desc);
            if ($char_len < 1 || $char_len > 1024) {
                _add_diag($d_line, $d_col);
            }
            if ($desc !~ /\AUse when /) {
                _add_diag($d_line, $d_col);
            }
        }
    }

    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Automatic correction is unavailable.',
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

Markdown::Tidy::Rule::MD304 - Invalid YAML front matter or skill metadata

=head1 SYNOPSIS

Check a skill file, substituting its actual pathname:

    mdtidy --noprofile --all=off --MD304=error --MD304-schema=skill \
        path/to/example/SKILL.md

Rule API:

    my $findings = $rule->check(
        document => $document,
        params   => { schema => 'skill' },
    );

=head1 DESCRIPTION

Require YAML front matter when enabled. The default policy is C<off>;
ordinary Markdown files need not contain metadata. C<schema> defaults to
C<yaml> and also accepts C<skill>. The rule is enabled explicitly rather than
by filename.

The check reads front-matter bytes from the current source revision.
MD302 validates UTF-8 before this decoded-document rule runs.

=head1 YAML SCHEMA

The document must start with a line containing exactly C<---> and contain
a subsequent closing line containing exactly C<---> or C<...>. LF, CRLF, and CR line
terminators are accepted, as is EOF immediately after the closing delimiter.
A delimiter later in the document does not supply the required opening line.
Missing delimiters are violations.

Only the enclosed YAML is parsed. It must contain one nonempty YAML document
with a mapping root. Empty content, malformed YAML, scalar or sequence roots,
and multiple documents are violations.

L<Markdown::Tidy::Util::YAML> uses L<YAML::PP> to load data and rejects explicit
tags, anchors, aliases, and duplicate mapping keys. It does not construct
application objects or load external resources.

=head1 SKILL SCHEMA

The C<skill> schema adds metadata constraints to the YAML checks: exactly
the keys C<name> and C<description> are required, each with a YAML string value.
Additional or missing keys are violations. Lengths count decoded Unicode
characters rather than encoded bytes.

C<name> must contain 1 through 64 characters and match
C<\A[a-z0-9]+(?:-[a-z0-9]+)*\z>. It must equal the basename of the stable
source directory retained by L<Markdown::Tidy::Document>, using an exact,
case-sensitive comparison. The output pathname does not determine this name.

C<description> must contain 1 through 1024 characters and start with literal
C<Use when> followed by one ASCII space (U+0020). Quoted and block-style YAML
strings are validated after decoding.

When C<name> has a string value but the source directory is unknown, the rule
reports a finding at line 1, column 1 because the directory comparison cannot
be checked. Independent metadata checks still run. The C<yaml> schema requires
no source-directory context.

=head1 DIAGNOSTICS AND METHODS

=head2 check(document => $document, params => $params)

Returns findings with the message C<Invalid YAML front matter or skill metadata>.
Parser errors use the reported line, adjusted for the opening delimiter, and
the parser's column when available. A non-mapping root is located at line 2,
column 1. Value and unexpected-key findings use the key's location when found;
missing keys, missing delimiters, empty YAML, and unknown directory context use
line 1, column 1. Multiple failed constraints can produce findings at the same
position. The diagnostic message does not distinguish individual constraints.

Metadata checks stop if YAML parsing fails. Unsupported C<schema> values are
configuration errors.

=head2 tidy(document => $document, params => $params)

Returns the same findings with C<unavailable> correction status and a
C<continue> scheduler action. Names, descriptions, extra keys, YAML spelling,
and the Markdown body remain unchanged.

=head1 SEE ALSO

L<Markdown::Tidy::Config>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Rules>

=cut
