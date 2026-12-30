package Markdown::Tidy::Rule::MD034;
use Moose;
use namespace::autoclean;
use Encode qw(encode);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD034',
        description           => 'Bare URL used',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-bare-urls'],
        tags                  => ['links', 'url'],
        parameters            => {'allow-quoted' => {type => 'boolean', default => 0}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $allow_quoted = $params->{'allow-quoted'} // $params->{allow_quoted} // 0;

    my $raw_lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $lines = Markdown::Tidy::Util::Span::masked_code_and_multiline_link_lines($doc, ' ', $raw_lines);

    # Identify front-matter line range
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my @diagnostics;
    my $line_no = 0;

    for my $str (@$lines) {
        $line_no++;
        if ($line_no <= $fm_end_line || ($doc->is_protected_line($line_no) || Markdown::Tidy::Util::Span::is_fenced_line($doc, $line_no))
            || $doc->is_literal_line($line_no)) {
            next;
        }

        # Mask a reference definition only if its opening bracket already
        # followed the same indentation before code was replaced with spaces.
        my ($indent, $definition) = $str =~ /\A(\s*)(\[[^\]]+\]:\s*\S+)/;
        if (defined $definition && index($raw_lines->[$line_no - 1], encode('UTF-8', $indent . '[')) == 0) {
            substr($str, length($indent), length($definition), ' ' x length($definition));
        }

        # Mask autolinks: <https?://...>
        $str =~ s{<https?://[^>]+>}{ ' ' x length($&) }ge;

        # Mask markdown links: [text](url)
        $str =~ s{\[(?:[^\[\]\\]|\\.)*\]\([^\)\\]*\)}{ ' ' x length($&) }ge;

        # Mask HTML tags: <a href="...">, etc.
        $str =~ s{<(?:[^<>]|\"[^\"]*\"|'[^']*')*>}{ ' ' x length($&) }ge;

        # Mask quoted URLs if allow-quoted is active
        if ($allow_quoted) {
            $str =~ s{\"https?://[^\"\s]*\"}{ ' ' x length($&) }ge;
            $str =~ s{'https?://[^'\s]*'}{ ' ' x length($&) }ge;
        }

        # Find bare URLs
        while ($str =~ m{https?://\S+}g) {
            my $col = $-[0] + 1;
            push @diagnostics, {
                rule       => 'MD034',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Bare URL used',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    }

    return \@diagnostics;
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
                message => 'Automatic repair is unavailable; bare URLs require manual review.',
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

Markdown::Tidy::Rule::MD034 - Bare URL used

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD034->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Detects bare C<http://> and C<https://> URLs outside recognized fences,
indented code, HTML blocks, and initial YAML front matter. The check skips URLs inside recognized
inline code spans, including spans that continue across physical lines in
a paragraph. It also skips recognized Markdown links with single-line labels,
reference definitions, autolinks, and HTML tags. For recognized links with
multiline labels, it skips the destination and checks the label for bare URLs.

C<allow-quoted> (boolean, default false) also exempts URLs enclosed directly in
single or double quotes. Automatic correction is unavailable because choosing
link syntax requires review.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
