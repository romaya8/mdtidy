package Markdown::Tidy::Rule::MD303;
use Moose;
use namespace::autoclean;
use Encode qw(decode encode FB_CROAK);
use Path::Tiny qw(path);
use URI::Escape qw(uri_unescape);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD303',
        description           => 'Missing referenced file',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    return [] unless defined $doc->source_dir;
    my $base_dir = path($doc->source_dir);

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $line_no = 0;
    my $line_start_byte = 0;

    my %ref_defs;
    my %used_refs;

    for (my $i = 0; $i < @$lines; $i++) {
        my $cur_line_no = $i + 1;
        my $raw_line = $lines->[$i];
        if ($doc->is_fenced_line($cur_line_no)) {
            next;
        }
        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { decode('UTF-8', $raw, FB_CROAK) } // $raw;

        if ($str =~ /\A\s*\[((?:[^\]\\]|\\.)+)\]:\s*(\S+)/) {
            my $label = lc($1);
            my $dest = $2;
            my $dest_col = index($str, $dest) + 1;
            $ref_defs{$label} = {
                dest   => $dest,
                line   => $cur_line_no,
                column => $dest_col,
            };
        }

        next if $doc->is_protected_line($cur_line_no);
        my $links = Markdown::Tidy::Util::Span::mask_escaped_brackets($str);
        while ($links =~ /!?\[(?:[^\]]*)\]\[([^\]]*)\]/g) {
            my $label = substr($str, $-[1], $+[1] - $-[1]);
            $used_refs{lc($label)} = 1 if length($label);
        }
        while ($links =~ /!?\[([^\]]+)\](?![(:\[])/g) {
            my $label = substr($str, $-[1], $+[1] - $-[1]);
            $used_refs{lc($label)} = 1;
        }
    }

    for (my $i = 0; $i < @$lines; $i++) {
        $line_no = $i + 1;
        my $raw_line = $lines->[$i];
        my $line_len = length($raw_line);

        if (($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no))) {
            $line_start_byte += $line_len;
            next;
        }

        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { decode('UTF-8', $raw, FB_CROAK) } // $raw;

        my $links = Markdown::Tidy::Util::Span::mask_escaped_brackets($str);
        while ($links =~ /!?\[(?:[^\]]*)\]\(([^)\s]+)(?:\s+[^)]*)?\)/g) {
            my $dest = substr($str, $-[1], $+[1] - $-[1]);
            my $dest_char_col = $-[1];
            my $match_prefix_bytes = length(encode('UTF-8', substr($str, 0, $dest_char_col)));
            my $match_byte = $line_start_byte + $match_prefix_bytes;

            if (!Markdown::Tidy::Util::Span::is_in_code_span($doc, $match_byte)) {
                if ($self->_is_missing_target($dest, $base_dir)) {
                    push @diagnostics, {
                        rule       => 'MD303',
                        line       => $line_no,
                        column     => $dest_char_col + 1,
                        policy     => $self->default_policy,
                        message    => 'Missing referenced file',
                        correction => {
                            status  => 'not-requested',
                            message => undef,
                        },
                    };
                }
            }
        }

        $line_start_byte += $line_len;
    }

    for my $label (sort keys %used_refs) {
        if (my $def = $ref_defs{$label}) {
            next if $doc->is_protected_line($def->{line});
            if ($self->_is_missing_target($def->{dest}, $base_dir)) {
                push @diagnostics, {
                    rule       => 'MD303',
                    line       => $def->{line},
                    column     => $def->{column},
                    policy     => $self->default_policy,
                    message    => 'Missing referenced file',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }
    }

    @diagnostics = sort { $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} } @diagnostics;
    return \@diagnostics;
}

sub _is_missing_target {
    my ($self, $dest, $base_dir) = @_;
    return 0 unless length($dest);
    return 0 if $dest =~ /\A#/;
    return 0 if $dest =~ /\A\/\//;
    if ($dest =~ /\A([a-zA-Z][a-zA-Z0-9+.-]*):(.*)\z/s) {
        my ($scheme, $rest) = ($1, $2);
        return 0 unless lc($scheme) eq 'file';
        if ($rest =~ /\A\/\/(?:localhost)?(\/.*)\z/i) {
            $dest = $1;
        } else {
            return 0;
        }
    }

    $dest =~ s/[?#].*\z//s;
    return 0 unless length($dest);

    my $unescaped = eval { uri_unescape($dest) } // $dest;

    my $target;
    if ($unescaped =~ /\A\//) {
        $target = path($unescaped);
    } else {
        $target = $base_dir->child($unescaped);
    }

    return !(-e $target);
}

sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Automatic repair is not available for missing referenced file',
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

Markdown::Tidy::Rule::MD303 - Missing referenced file

=head1 DESCRIPTION

Check local destinations in Markdown inline links, images, and used
reference definitions. The default policy is C<error>. A missing target produces
a diagnostic at its destination. Used reference labels are compared
case-insensitively, and each used definition is checked once. Undefined labels
and unused definitions produce no finding.

Relative destinations use the document's stable source directory, regardless
of the output location. If no source directory is known, the entire check is
skipped. Stdin and scalar content without a source pathname therefore receive
no MD303 findings. The rule has no parameters.

=head1 DESTINATION RESOLUTION

Empty destinations, fragment-only links, protocol-relative URLs, and URI
schemes other than C<file:> are skipped. Local file URIs are accepted in the
forms C<file:///path> and C<file://localhost/path>; other authorities and file
URI forms are skipped. Raw HTML attributes and paths written as ordinary prose
are outside scope.

The query and fragment are removed before percent-decoding the path once.
C<guide.md#install> checks C<guide.md>, while C<name%23part.md> checks a filename
containing C<#>. Markdown escapes and character references in destinations
are not decoded. Shell variables and C<~> are not expanded.

Relative paths are resolved against the source directory. Absolute paths start
at filesystem root; C<..> components are allowed. Existence is checked with
Perl's C<-e> operator: existing files and directories are accepted, target
symlinks are followed, and dangling symlinks are reported. A false existence
test produces a missing-target finding, including when access restrictions
prevent the target from being found. The rule does not read target contents
or check fragments; MD305 handles heading anchors separately.

Recognized fenced-code lines are skipped, and inline-link destinations inside
recognized code spans are ignored. Reference collection is line-based and
does not exclude inline code spans. A backslash-escaped square bracket does
not delimit a link. There is no separate exclusion for indented code or front
matter in this rule. No network requests are made, and target files are never
changed.

=head1 METHODS

=head2 check(document => $document, params => $params)

Returns missing-target diagnostics in source order, or an empty array reference
when the source directory is unknown. The document remains unchanged.

=head2 tidy(document => $document, params => $params)

Returns the same findings with C<unavailable> correction status and a
C<continue> scheduler action. The intended target or replacement destination
cannot be inferred, so neither the Markdown source nor filesystem targets change.

=head1 SEE ALSO

L<Markdown::Tidy::Rule>, L<Markdown::Tidy::Rules>,
L<Markdown::Tidy::Config>, L<Markdown::Tidy::Document>

=cut
