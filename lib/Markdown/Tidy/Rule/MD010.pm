package Markdown::Tidy::Rule::MD010;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD010',
        description           => 'Hard tabs',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['no-hard-tabs'],
        tags                  => ['whitespace', 'hard_tab'],
        parameters            => {'ignore-code-blocks' => {type => 'boolean', default => 0}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $ignore_code_blocks = $params->{'ignore-code-blocks'} // 0;

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $line_no = 0;
    for my $line (@$lines) {
        $line_no++;
        next if $doc->is_protected_line($line_no);
        if ($ignore_code_blocks) {
            next if $doc->is_fenced_line($line_no);
        }
        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        if ($raw =~ /\t/) {
            my ($before) = ($raw =~ /\A([^\t]*)\t/);
            my $col = length(decode('UTF-8', $before, FB_CROAK)) + 1;
            push @diagnostics, {
                rule       => 'MD010',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Hard tabs.',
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
                message => 'Automatic repair is unavailable; tab expansion requires manual review.',
            },
        };
    }
    return {
        diagnostics => \@tidy_diagnostics,
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD010 - Hard tabs

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD010->new;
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

Report the first literal tab on each physical line. With
C<ignore-code-blocks> enabled, skip recognized fenced-code lines.

=head1 RULE METADATA

Rule ID: C<MD010>.

Alias: C<no-hard-tabs>.

Tags: C<whitespace>, C<hard_tab>.

=head1 PARAMETERS

C<ignore-code-blocks> (boolean; default false) skips lines recognized as
fenced code. Indented code is still checked.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
tab expansion requires manual review.

=head1 CORRECTION LIMITS

Automatic tab expansion is unavailable because a fixed number of spaces may
change alignment or code. Under C<fix>, findings retain an unavailable-correction
explanation and tabs remain unchanged. MD009 can independently remove trailing
tabs under its own policy.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
