package Markdown::Tidy::Rule::MD033;
use Moose;
use namespace::autoclean;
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

    # A tag takes its backticks before code does, so no tag contains a code span.
    # Fill code with a character that the tag pattern excludes.
    my $lines = Markdown::Tidy::Util::Span::masked_code_lines($doc, "\0");
    my @diagnostics;
    my $line_no = 0;
    my $in_comment = 0;

    for my $str (@$lines) {
        $line_no++;
        my $kind = $doc->line_kind($line_no) // '';
        $in_comment = 0 if $kind ne 'html';
        next if $doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no) || $kind eq 'code';

        # Mask HTML comments <!-- ... -->. In an HTML block, a comment can span
        # lines and its text is no HTML.
        if ($in_comment) {
            next unless $str =~ s/\A.*?-->/' ' x length($&) /e;
            $in_comment = 0;
        }
        $str =~ s/<!--.*?-->/' ' x length($&) /ge;
        $in_comment = 1 if $kind eq 'html' && $str =~ s/<!--.*//s;

        while ($str =~ /(<\/?([a-zA-Z][a-zA-Z0-9-]*)(?:\s+[^>\0]*?)?\/?>)/g) {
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
fenced and indented code, recognized inline code spans, and comments. A comment
over several lines is recognized only in an HTML block, for example when it
starts its first line, not in the middle of a paragraph. Element names are
compared case-insensitively.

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
