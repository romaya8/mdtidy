package Markdown::Tidy::Rule::MD036;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::List;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD036',
        description           => 'Emphasis used instead of a header',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-emphasis-as-header'],
        tags                  => ['headers', 'emphasis'],
        parameters            => {'punctuation' => {type => 'string', default => '.,;:!?'}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $punctuation = exists $params->{punctuation} ? $params->{punctuation} : '.,;:!?';

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    # Identify front-matter line range
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my $punct_re = (defined($punctuation) && length($punctuation))
        ? qr/[\Q$punctuation\E]\z/
        : qr/(?!)/;

    my @diagnostics;
    my $num_lines = scalar(@$lines);
    my $block_end;

    for my $i (0 .. $#$lines) {
        my $line_no = $i + 1;
        if ($line_no <= $fm_end_line || ($doc->is_protected_line($line_no) || Markdown::Tidy::Util::Span::is_fenced_line($doc, $line_no))) {
            next;
        }

        # Single-line paragraph check: a blank line, a document boundary, a heading or a
        # thematic break must come before, a blank line or a document boundary after
        if ($i > $fm_end_line && $lines->[$i - 1] !~ /\A\s*\z/) {
            # Four spaces make it indented code here.
            next if $lines->[$i] !~ /\A {0,3}[*_]/;
            $block_end //= _block_end_lines($doc, $lines);
            next if !$block_end->{$i};
        }
        if ($i < $#$lines) {
            (my $next = $lines->[$i + 1]) =~ s/(?:\r\n|\r|\n)\z//;
            next if $next !~ /\A\s*\z/;
        }

        (my $raw) = ($lines->[$i] =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { decode('UTF-8', $raw, FB_CROAK) } // $raw;

        my $lead_spaces = '';
        if ($str =~ /\A(\s+)/) {
            $lead_spaces = $1;
        }
        (my $trimmed = $str) =~ s/\A\s+//;
        $trimmed =~ s/\s+\z//;

        # "***" and "_ _ _" are thematic breaks, not emphasis around a marker.
        next if Markdown::Tidy::Util::List::is_thematic_break($trimmed);

        # "* b *" is a list item: a space follows its first star.
        next if Markdown::Tidy::Util::List::container_prefix_length($trimmed);

        if ($trimmed =~ /\A(\*{1,2}|_{1,2})(.*?)\1\z/) {
            my ($marker, $inner) = ($1, $2);
            # Exclude empty inner text or links or html tags
            next unless $inner =~ /\S/;
            next if $inner =~ /\[.*?\]\(.*?\)/ || $inner =~ /<.*?>/;
            next if $inner =~ $punct_re;

            push @diagnostics, {
                rule       => 'MD036',
                line       => $line_no,
                column     => length($lead_spaces) + 1,
                policy     => $self->default_policy,
                message    => 'Emphasis used instead of a header',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    }

    return \@diagnostics;
}

# Numbers of the lines that end a heading or are a thematic break.
sub _block_end_lines {
    my ($doc, $lines) = @_;
    my %end;
    for my $i (0 .. $#$lines) {
        $end{$i + 1} = 1
            if $lines->[$i] =~ /\A {0,3}([^\r\n]*)/ && Markdown::Tidy::Util::List::is_thematic_break($1);
    }
    for my $heading (@{Markdown::Tidy::Util::Heading::find_headings($doc)}) {
        my ($line, $underline) = @$heading{qw(line underline_line)};
        # "===" and "--" are plain text after a quote, a list item, a thematic
        # break or another underline.
        next if $underline && ($end{$line}
            || Markdown::Tidy::Util::List::container_prefix_length($lines->[$line - 1]));
        $end{$underline // $line} = 1;
    }
    return \%end;
}

sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    my @tidy_diagnostics;
    for my $d (@$diagnostics) {
        push @tidy_diagnostics, {
            %$d,
            correction => {
                status  => 'unavailable',
                message => 'Automatic repair is unavailable; emphasis used instead of a header requires editorial review.',
            },
        };
    }
    return {
        action      => 'continue',
        diagnostics => \@tidy_diagnostics,
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD036 - Emphasis used instead of a header

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD036->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects single-line paragraphs consisting entirely of emphasis or strong
emphasis. A blank line, the start of the document, a heading or a thematic break
must come directly before the line, and a blank line or the end of the document
directly after it. Initial YAML front matter and recognized fenced-code lines
are excluded, as are emphasized text containing inline links or angle-bracket
content.

A thematic break such as C<***> or C<_ _ _> is not emphasis and is not reported.
Neither is a list item such as C<* text *>.

C<punctuation> (string; default C<.,;:!?>) lists terminal characters that exempt
a paragraph. An empty string removes that exemption. Automatic conversion to a
heading is unavailable because the intended outline requires editorial review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
