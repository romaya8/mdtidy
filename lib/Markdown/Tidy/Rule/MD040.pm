package Markdown::Tidy::Rule::MD040;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD040',
        description           => 'Fenced code blocks should have a language specified',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['fenced-code-language'],
        tags                  => ['code', 'language'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;

    my $in_fence = 0;
    my $fence_char = '';
    my $fence_len = 0;

    for (my $i = 0; $i < @$lines; $i++) {
        my $line_no = $i + 1;
        if ($doc->is_protected_line($line_no)) {$in_fence = 0; next}
        my $raw = $lines->[$i];
        $raw =~ s/\r?\n\z//;

        if (!$in_fence) {
            if ($raw =~ /\A {0,3}(`{3,}|~{3,})(.*?)\z/) {
                $in_fence = 1;
                $fence_char = substr($1, 0, 1);
                $fence_len = length($1);
                my $info = $2;
                $info =~ s/\A\s+//;
                $info =~ s/\s+\z//;

                if (!length($info)) {
                    push @diagnostics, {
                        rule       => 'MD040',
                        line       => $line_no,
                        column     => 1,
                        policy     => $self->default_policy,
                        message    => 'Fenced code blocks should have a language specified',
                        correction => {
                            status  => 'not-requested',
                            message => undef,
                        },
                    };
                }
            }
        }
        else {
            if ($raw =~ /\A {0,3}\Q$fence_char\E{$fence_len,}\s*\z/) {
                $in_fence = 0;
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
            message => 'Automatic repair is not available for fenced code language',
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

Markdown::Tidy::Rule::MD040 - Fenced code blocks should have a language specified

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD040->new;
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

Report backtick or tilde fence openers with an empty info string after
trimming whitespace. Fences may have up to three leading spaces. Any nonempty
info string satisfies the check; language names are not validated.

=head1 RULE METADATA

Rule ID: C<MD040>.

Alias: C<fenced-code-language>.

Tags: C<code>, C<language>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
the intended language is unknown.

=head1 CORRECTION LIMITS

Automatic correction is unavailable because the intended language is unknown.
The rule leaves info strings unchanged.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
