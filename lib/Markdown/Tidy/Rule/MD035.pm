package Markdown::Tidy::Rule::MD035;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD035',
        description           => 'Horizontal rule style',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['hr-style'],
        tags                  => ['hr'],
        parameters            => {'style' => {type => 'thematic-break', default => 'consistent'}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $target_style = $params->{style} // 'consistent';

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $expected_style = $target_style eq 'consistent' ? undef : $target_style;

    my $front_matter_end_idx = -1;
    if (@$lines && $lines->[0] =~ /\A---\r?\n\z/) {
        for my $k (1 .. $#$lines) {
            if ($lines->[$k] =~ /\A(?:---|\.\.\.)\s*\z/) {
                if ($k > 1) {
                    $front_matter_end_idx = $k;
                }
                last;
            }
            if ($lines->[$k] =~ /\A\s*\z/) {
                last;
            }
        }
    }

    for (my $i = 0; $i < @$lines; $i++) {
        my $line_no = $i + 1;
        my $raw = $lines->[$i];
        $raw =~ s/\r?\n\z//;

        if ($i <= $front_matter_end_idx) {
            next;
        }

        if (($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no))) {
            next;
        }

        # Check thematic break
        if ($raw =~ /\A {0,3}([-_*])(?:\s*\1){2,}\s*\z/) {
            # Check if this line is preceded by a non-blank line (Setext heading)
            if ($i > 0) {
                my $prev = $lines->[$i - 1];
                $prev =~ s/\r?\n\z//;
                if ($prev =~ /\S/ && $prev !~ /\A {0,3}([-_*])(?:\s*\1){2,}\s*\z/ && !($doc->is_protected_line($i) || $doc->is_fenced_line($i))) {
                    next;
                }
            }

            my $trimmed = $raw;
            $trimmed =~ s/\A\s+//;
            $trimmed =~ s/\s+\z//;

            if (!defined $expected_style) {
                $expected_style = $trimmed;
            }
            elsif ($trimmed ne $expected_style) {
                push @diagnostics, {
                    rule       => 'MD035',
                    line       => $line_no,
                    column     => 1,
                    policy     => $self->default_policy,
                    message    => 'Horizontal rule style',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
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
            message => 'Automatic repair is not available for horizontal rule style',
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

Markdown::Tidy::Rule::MD035 - Horizontal rule style

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD035->new;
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

Compare thematic-break source spelling, after trimming surrounding
whitespace, with the first recognized break or an explicit C<style> value.
Recognize lines with up to three leading spaces, at least three identical
C<->, C<_>, or C<*> markers, and whitespace between or after markers.

Skip recognized fenced code and an initial front-matter block. A candidate
immediately after a nonblank line is skipped unless that preceding line is
itself a thematic-break candidate or lies in a fence. Container-prefixed
breaks are not recognized. This is a line-based check rather than a complete
Markdown block parser.

=head1 RULE METADATA

Rule ID: C<MD035>.

Alias: C<hr-style>.

Tags: C<hr>.

=head1 PARAMETERS

C<style> accepts C<consistent> (the default) or a thematic-break string
such as C<--->, C<***>, or C<* * *>. An explicit value must contain at least
three identical C<->, C<_>, or C<*> markers, with only ASCII spaces or tabs
between or after them and at most three leading spaces. It contains no
newline or container prefix. See L<Markdown::Tidy::Config> for validation.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
automatic style replacement is unavailable.

=head1 CORRECTION LIMITS

Automatic style replacement is unavailable. The rule reports mismatched
breaks and preserves their source spelling.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
