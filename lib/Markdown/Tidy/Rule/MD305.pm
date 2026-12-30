package Markdown::Tidy::Rule::MD305;
use Moose;
use namespace::autoclean;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use Path::Tiny qw(path);
use URI::Escape qw(uri_unescape);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD305',
        description           => 'Missing local heading anchor',
        implementation_status => 'ready',
        default_policy        => 'off',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {},
    };
}

sub _document_anchors {
    my ($self, $doc) = @_;
    my $headings = Markdown::Tidy::Util::Heading::find_headings($doc, include_protected => 1);
    my %anchors;
    for my $h (@$headings) {
        $anchors{$h->{slug}} = 1 if defined $h->{slug} && length($h->{slug});
    }
    return \%anchors;
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $code_masked = Markdown::Tidy::Util::Span::masked_code_lines($doc, 'x', $lines);
    my @diagnostics;

    my $current_anchors = $self->_document_anchors($doc);
    my %external_anchors_cache;

    my %ref_defs;
    my %used_refs;

    # Pass 1: find reference definitions and used references
    for (my $i = 0; $i < @$lines; $i++) {
        my $cur_line_no = $i + 1;
        my $raw_line = $lines->[$i];
        next if $doc->is_fenced_line($cur_line_no) || $doc->is_literal_line($cur_line_no);

        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { my $c = $raw; decode('UTF-8', $c, FB_CROAK) } // $raw;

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

        # Track used reference links (excluding images ![...])
        next if $doc->is_protected_line($cur_line_no);
        my $links = Markdown::Tidy::Util::Span::mask_escaped_brackets($code_masked->[$i]);
        while ($links =~ /(?<!\!)\[(?:[^\]]*)\]\[([^\]]*)\]/g) {
            my $label = substr($str, $-[1], $+[1] - $-[1]);
            $used_refs{lc($label)} = 1 if length($label);
        }
        while ($links =~ /(?<!\!)\[([^\]]+)\](?![(:\[])/g) {
            my $label = substr($str, $-[1], $+[1] - $-[1]);
            $used_refs{lc($label)} = 1;
        }
    }

    my $check_destination = sub {
        my ($dest, $line_no, $col) = @_;
        return if $doc->is_protected_line($line_no);
        return unless defined $dest && length($dest);

        return unless $dest =~ /\A([^#]*)#(.*)\z/;
        my ($dest_path, $fragment) = ($1, $2);
        return unless length($fragment);

        # Ignore remote schemes
        if ($dest_path =~ /\A([a-zA-Z][a-zA-Z0-9+.-]*):(.*)\z/s) {
            my ($scheme, $rest) = (lc($1), $2);
            return unless $scheme eq 'file';
            if ($rest =~ /\A\/\/(?:localhost)?(\/.*)\z/i) {
                $dest_path = $1;
            }
            else {
                return;
            }
        }

        my $decoded_frag = eval { my $c = uri_unescape($fragment); decode('UTF-8', $c, FB_CROAK) } // uri_unescape($fragment);

        # Same-document link
        if ($dest_path eq '') {
            if (!exists $current_anchors->{$decoded_frag}) {
                push @diagnostics, {
                    rule       => 'MD305',
                    line       => $line_no,
                    column     => $col,
                    policy     => $self->default_policy,
                    message    => 'Missing local heading anchor',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
            return;
        }

        # Local target path: skip if source_dir is unknown
        return unless defined $doc->source_dir;

        my $target_path = path($dest_path);
        $target_path = path($doc->source_dir)->child($dest_path) if $target_path->is_relative;

        # Check if target resolves to the current document's source_path
        if (defined $doc->source_path) {
            my $source_abs = path($doc->source_path)->absolute;
            if ($target_path->absolute eq $source_abs) {
                if (!exists $current_anchors->{$decoded_frag}) {
                    push @diagnostics, {
                        rule       => 'MD305',
                        line       => $line_no,
                        column     => $col,
                        policy     => $self->default_policy,
                        message    => 'Missing local heading anchor',
                        correction => {
                            status  => 'not-requested',
                            message => undef,
                        },
                    };
                }
                return;
            }
        }

        # External file: only inspect regular .md or .markdown files
        return unless $target_path =~ /\.(?:md|markdown)\z/i;
        # If file does not exist, it belongs to MD303; skip in MD305
        return unless $target_path->is_file;

        my $canon = $target_path->absolute->stringify;
        if (!exists $external_anchors_cache{$canon}) {
            my $raw_bytes = eval { $target_path->slurp_raw };
            if ($@) {
                croak "Failed to read target file $canon: $@";
            }
            my $copy = $raw_bytes;
            my $is_utf8 = eval { decode('UTF-8', $copy, FB_CROAK); 1 };
            if (!$is_utf8) {
                $external_anchors_cache{$canon} = { invalid_utf8 => 1 };
            }
            else {
                my $ext_doc = Markdown::Tidy::Document->new(
                    bytes       => $raw_bytes,
                    protect_start => $doc->protect_start,
                    protect_end => $doc->protect_end,
                    source_path => $canon,
                    source_dir  => $target_path->parent->stringify,
                );
                $external_anchors_cache{$canon} = {
                    anchors => $self->_document_anchors($ext_doc),
                };
            }
        }

        my $cache_entry = $external_anchors_cache{$canon};
        if ($cache_entry->{invalid_utf8}) {
            push @diagnostics, {
                rule       => 'MD305',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Target file contains invalid UTF-8',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
        elsif (!exists $cache_entry->{anchors}{$decoded_frag}) {
            push @diagnostics, {
                rule       => 'MD305',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Missing local heading anchor',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    };

    # Pass 2: check inline links
    for (my $i = 0; $i < @$lines; $i++) {
        my $cur_line_no = $i + 1;
        next if $doc->is_protected_line($cur_line_no);
        my $raw_line = $lines->[$i];
        next if $doc->is_fenced_line($cur_line_no) || $doc->is_literal_line($cur_line_no);

        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $copy = $raw;
        my $str = eval { decode('UTF-8', $copy, FB_CROAK) } // $raw;

        # Match inline links: [text](dest) not preceded by !
        my $links = Markdown::Tidy::Util::Span::mask_escaped_brackets($code_masked->[$i]);
        while ($links =~ /(?<!\!)\[(?:[^\]]*)\]\(([^)]+)\)/g) {
            my $raw_dest = substr($str, $-[1], $+[1] - $-[1]);
            my $col = $-[1] + 1;
            my $dest = ($raw_dest =~ /\A<([^>]+)>(?:\s+.*)?\z/s)
                ? $1
                : ($raw_dest =~ /\A(\S+)(?:\s+.*)?\z/s)
                ? $1
                : $raw_dest;

            $check_destination->($dest, $cur_line_no, $col);
        }
    }

    # Pass 3: check used reference definitions once
    for my $label (sort keys %used_refs) {
        if (my $def = $ref_defs{$label}) {
            $check_destination->($def->{dest}, $def->{line}, $def->{column});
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

Markdown::Tidy::Rule::MD305 - Missing local heading anchor

=head1 SYNOPSIS

Check whitespace, local files, and heading anchors, substituting the actual
source pathname:

    mdtidy --noprofile --all=off --MD009=error --MD047=error \
        --MD303=error --MD305=error path/to/example/SKILL.md

=head1 DESCRIPTION

Check nonempty fragments in Markdown inline and reference-style links to
local heading anchors. The default policy is C<off>; enabling the rule selects
the heading-ID convention below. Renderer-specific IDs may differ. The rule
has no parameters. Brackets inside code spans are not read as links.

Fragment-only links use the current document revision, including for stdin or
scalar content. Links with a target pathname require a known source directory;
relative paths are resolved against it, and absolute paths remain absolute.
Remote URI schemes and nonlocal file authorities are skipped. Local file URIs
use C<file:///path> or C<file://localhost/path>.

Fragments are percent-decoded once and decoded as UTF-8 when possible, then
compared exactly without lowercasing. Undecodable fragment bytes fall back to
their percent-decoded byte spelling. Unlike MD303, this rule does not
percent-decode target pathnames or remove query strings from them. Markdown
escapes and character references are not decoded in destinations.

If a target's absolute pathname equals the document's absolute source pathname,
the current in-memory heading set is used. This is a pathname comparison,
without symlink resolution. Other targets are inspected only when they are
existing regular files with a case-insensitive C<.md> or C<.markdown> extension.
Each external target is read once per check. Missing targets, directories,
and other file types are skipped; MD303 separately reports missing files.

A target read failure is an operational error. Invalid UTF-8 in a target
produces C<Target file contains invalid UTF-8> at the link destination.
External targets are never modified, and the rule makes no network requests.

=head1 HEADING IDS

L<Markdown::Tidy::Util::Heading/find_headings> supplies ATX and Setext
headings, excluding recognized fences, HTML blocks, indented code, and initial
front matter. The helper
uses source heading text rather than rendered visible text. Formatting marks,
link destinations, HTML text, escapes, and entities can therefore affect IDs.

Each heading's text is lowercased. Characters other than Unicode letters,
numbers, whitespace, underscores, and hyphens are removed. Surrounding
whitespace is trimmed, and each internal whitespace run becomes one hyphen.
No Unicode normalization or additional case folding is applied. An empty slug
supplies no anchor.

The first unused slug becomes the ID. Collisions receive C<-1>, C<-2>, and so
on until an unused ID is found, including collisions with earlier literal
slugs. Headings C<Setup>, C<Setup>, and C<Setup-1> receive C<setup>, C<setup-1>,
and C<setup-1-1>. IDs share one document-wide namespace. Explicit HTML IDs,
custom heading attributes, and site-generated anchors are outside scope.

Protected headings remain anchor targets. Fences inside each protected region
affect only that region's anchors; an unclosed payload fence cannot hide
outside headings. Links originating inside protected regions are not checked.
Protected reference definitions remain available for outside links without
producing diagnostics at those definitions. See
L<Markdown::Tidy/PROTECTED REGIONS>.

=head1 METHODS AND DIAGNOSTICS

=head2 check(document => $document, params => $params)

Returns C<Missing local heading anchor> at a link destination whose fragment
is absent from the target's ID set. The message does not include the target or
requested anchor. A used reference definition is checked once; undefined labels
and unused definitions produce no finding.

Fenced code, indented code and HTML blocks, including comments, are skipped, and
so are links and references inside code spans. A backslash-escaped square bracket
does not delimit a link. Front matter is not separately masked during link
scanning. Image destinations and raw HTML attributes are outside scope.

=head2 tidy(document => $document, params => $params)

Returns the same findings with C<unavailable> correction status and a
C<continue> scheduler action. Headings, fragments, and target files remain
unchanged. Other enabled rules may edit the source; subsequent checks use its
current revision.

=head1 SEE ALSO

L<Markdown::Tidy::Rule::MD303>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Config>, L<Markdown::Tidy::Rules>

=cut
