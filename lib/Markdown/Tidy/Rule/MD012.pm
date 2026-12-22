package Markdown::Tidy::Rule::MD012;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD012',
        description           => 'Multiple consecutive blank lines',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['no-multiple-blanks'],
        tags                  => ['whitespace', 'blank_lines'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $prev_blank = 0;
    my $line_no = 0;
    for my $line (@$lines) {
        $line_no++;
        if (($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no))) {
            $prev_blank = 0;
            next;
        }
        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        if ($raw =~ /\A[ \t]*\z/) {
            if ($prev_blank) {
                push @diagnostics, {
                    rule       => 'MD012',
                    line       => $line_no,
                    column     => 1,
                    policy     => $self->default_policy,
                    message    => 'Multiple consecutive blank lines.',
                    correction => {
                        status  => 'not-requested',
                        message => undef,
                    },
                };
            }
            $prev_blank = 1;
        }
        else {
            $prev_blank = 0;
        }
    }
    return \@diagnostics;
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @violations;
    my $prev_blank = 0;
    my $line_no = 0;
    my $offset = 0;
    for my $line (@$lines) {
        $line_no++;
        my $len = length($line);
        if (($doc->is_protected_line($line_no) || $doc->is_fenced_line($line_no))) {
            $prev_blank = 0;
            $offset += $len;
            next;
        }
        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        if ($raw =~ /\A[ \t]*\z/) {
            if ($prev_blank) {
                push @violations, [$offset, $offset + $len];
            }
            $prev_blank = 1;
        }
        else {
            $prev_blank = 0;
        }
        $offset += $len;
    }

    my $delta = 0;
    for my $v (@violations) {
        my $cur_start = $v->[0] + $delta;
        my $cur_end = $v->[1] + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD012',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => '',
            reason      => 'multiple consecutive blank lines',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta -= ($v->[1] - $v->[0]);
    }

    return {
        diagnostics => [],
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD012 - Multiple consecutive blank lines

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD012->new;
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

Report each blank physical line after the first in a consecutive run outside
recognized fenced code. A blank line contains only ASCII spaces or tabs before
its optional line terminator. Fenced lines reset the run; indented code and
front matter have no separate exemption.

=head1 RULE METADATA

Rule ID: C<MD012>.

Alias: C<no-multiple-blanks>.

Tags: C<whitespace>, C<blank_lines>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Removes repeated blank lines through L<Markdown::Tidy::Edit> objects against
the current revision. Returns empty diagnostics and a C<continue> scheduler
action. A prior C<check> call is unnecessary; the engine calls this method only
under C<fix>.

=head1 CORRECTION LIMITS

Remove every repeated blank line in each detected run, retaining the first
line and its bytes. Container-prefixed lines are not blank for this check.
MD047 separately handles trailing blank lines and line-ending normalization.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
