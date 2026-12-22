package Markdown::Tidy::Rule::MD031;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD031',
        description           => 'Fenced code blocks should be surrounded by blank lines',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['blanks-around-fences'],
        tags                  => ['code', 'blank_lines'],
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
    my $opener_line = 0;

    for (my $i = 0; $i < @$lines; $i++) {
        my $line_no = $i + 1;
        if ($doc->is_protected_line($line_no)) {$in_fence = 0; next}
        my $raw = $lines->[$i];
        $raw =~ s/\r?\n\z//;

        if (!$in_fence) {
            # A backtick fence's info string cannot contain backticks (CommonMark).
            if ($raw =~ /\A {0,3}(`{3,}|~{3,})/ && $raw !~ /\A {0,3}`{3,}+[^`]*`/) {
                $in_fence = 1;
                $fence_char = substr($1, 0, 1);
                $fence_len = length($1);
                $opener_line = $line_no;

                if ($i > 0) {
                    my $prev = $lines->[$i - 1];
                    $prev =~ s/\r?\n\z//;
                    if ($prev !~ /\A\s*\z/) {
                        push @diagnostics, {
                            rule       => 'MD031',
                            line       => $opener_line,
                            column     => 1,
                            policy     => $self->default_policy,
                            message    => 'Fenced code blocks should be surrounded by blank lines',
                            correction => {
                                status  => 'not-requested',
                                message => undef,
                            },
                        };
                    }
                }
            }
        }
        else {
            if ($raw =~ /\A {0,3}\Q$fence_char\E{$fence_len,}\s*\z/) {
                my $closer_line = $line_no;
                $in_fence = 0;

                if ($i < $#$lines) {
                    my $next = $lines->[$i + 1];
                    $next =~ s/\r?\n\z//;
                    if ($next !~ /\A\s*\z/) {
                        push @diagnostics, {
                            rule       => 'MD031',
                            line       => $closer_line,
                            column     => 1,
                            policy     => $self->default_policy,
                            message    => 'Fenced code blocks should be surrounded by blank lines',
                            correction => {
                                status  => 'not-requested',
                                message => undef,
                            },
                        };
                    }
                }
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
            message => 'Automatic repair is not available for fenced code block blank lines',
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

Markdown::Tidy::Rule::MD031 - Fenced code blocks should be surrounded by blank lines

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD031->new;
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

Check for a blank line before a fenced-code opener and after its closer,
unless the fence touches the corresponding document boundary. Recognize
backtick or tilde fences with up to three leading spaces. As in CommonMark, a
backtick run followed by text containing a backtick is not a fence opener but
paragraph text, such as the inline code span C<``` `` ```>. An unclosed fence
has no trailing-separator check.

=head1 RULE METADATA

Rule ID: C<MD031>.

Alias: C<blanks-around-fences>.

Tags: C<code>, C<blank_lines>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
automatic separator insertion is unavailable.

=head1 CORRECTION LIMITS

Automatic separator insertion is unavailable. The source, including fence
markers and code payloads, remains unchanged.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
