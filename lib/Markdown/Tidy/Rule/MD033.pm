package Markdown::Tidy::Rule::MD033;
use Moose;
use namespace::autoclean;
use Encode qw(decode encode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Span;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD033',
        description           => 'Inline HTML',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-inline-html'],
        tags                  => ['html'],
        parameters            => {'allowed-elements' => {type => 'elements', default => []}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $allowed_param = $params->{'allowed-elements'} // [];
    my @allowed_list = ref($allowed_param) eq 'ARRAY' ? @$allowed_param : split(/\s*,\s*/, $allowed_param);
    my %allowed = map { lc($_) => 1 } @allowed_list;

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $line_no = 0;
    my $line_start_byte = 0;

    for my $raw_line (@$lines) {
        $line_no++;
        my $line_len = length($raw_line);

        if (($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no))) {
            $line_start_byte += $line_len;
            next;
        }

        my ($raw) = ($raw_line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        my $str = eval { decode('UTF-8', $raw, FB_CROAK) } // $raw;

        # Mask HTML comments <!-- ... -->
        $str =~ s/<!--.*?-->/' ' x length($&) /ge;

        while ($str =~ /(<\/?([a-zA-Z][a-zA-Z0-9-]*)(?:\s+[^>]*?)?\/?>)/g) {
            my $tag_match = $1;
            my $tag_name = lc($2);
            my $char_col = $-[0];

            # Skip autolinks
            if ($tag_match =~ /\A<(?:https?|ftp|mailto):/i || $tag_match =~ /\A<[^\s>]+@[^\s>]+>/) {
                next;
            }

            if ($allowed{$tag_name}) {
                next;
            }

            my $match_prefix_bytes = length(encode('UTF-8', substr($str, 0, $char_col)));
            my $match_byte = $line_start_byte + $match_prefix_bytes;

            if (!Markdown::Tidy::Util::Span::is_in_code_span($doc, $match_byte)) {
                push @diagnostics, {
                    rule       => 'MD033',
                    line       => $line_no,
                    column     => $char_col + 1,
                    policy     => $self->default_policy,
                    message    => 'Inline HTML',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
        }

        $line_start_byte += $line_len;
    }

    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Automatic repair is not available for inline HTML',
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

Markdown::Tidy::Rule::MD033 - Inline HTML

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD033->new;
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

Report opening and closing HTML tags except allowed elements, ignoring
fenced code, recognized inline code spans, and comments that open and close on
the same physical line. Element names are compared case-insensitively.

=head1 RULE METADATA

Rule ID: C<MD033>.

Alias: C<no-inline-html>.

Tags: C<html>.

=head1 PARAMETERS

C<allowed-elements> (element list; default empty) names HTML elements to
permit. Names are compared case-insensitively. The rule accepts an array
reference or a comma-separated string; see L<Markdown::Tidy::Config> for
configuration syntax.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
automatic HTML conversion is unavailable.

=head1 CORRECTION LIMITS

Automatic HTML conversion is unavailable. Attributes and element semantics
may lack Markdown equivalents, so the source remains unchanged.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
