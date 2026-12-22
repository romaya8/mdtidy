package Markdown::Tidy::Rule::MD009;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD009',
        description           => 'Trailing spaces',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['no-trailing-spaces'],
        tags                  => ['whitespace'],
        parameters            => {'br-spaces' => {type => 'integer', default => 0, min => 0}},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $br_spaces = $params->{'br-spaces'} // 0;

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;
    my $line_no = 0;
    for my $line (@$lines) {
        $line_no++;
        next if $doc->is_protected_line($line_no);
        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        if ($raw =~ /([ \t]+)\z/) {
            my $trailing = $1;
            if ($br_spaces >= 2 && $trailing eq (' ' x $br_spaces)) {
                next;
            }
            my $leading = substr($raw, 0, length($raw) - length($trailing));
            my $col = length(decode('UTF-8', $leading, FB_CROAK)) + 1;
            push @diagnostics, {
                rule       => 'MD009',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'Trailing spaces.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    }
    return \@diagnostics;
}

sub _payload_lines {
    my ($doc) = @_;
    my @spans = map {$_->{content_span}} @{$doc->fences};
    my ($offset, $line_no) = (0, 0);
    my %payload;
    for my $line (@{Markdown::Tidy::Util::Bytes::lines($doc->bytes)}) {
        $line_no++;
        $payload{$line_no} = 1
            if grep {$offset >= $_->[0] && $offset < $_->[1]} @spans;
        $offset += length($line);
    }
    return \%payload;
}

sub assess {
    my ($self, %args) = @_;
    my $payload = _payload_lines($args{document});
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        next unless $payload->{$d->{line}};
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Trailing whitespace in fenced code is preserved because it may be significant.',
        };
    }
    return {diagnostics => $diagnostics};
}

sub tidy {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $params = $args{params} // {};
    my $br_spaces = $params->{'br-spaces'} // 0;

    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my $payload = _payload_lines($doc);
    my @violations;
    my ($offset, $line_no) = (0, 0);
    for my $line (@$lines) {
        $line_no++;
        if ($payload->{$line_no} || $doc->is_protected_byte($offset)) {
            $offset += length($line);
            next;
        }
        my ($raw) = ($line =~ /\A(.*?)(\r\n|\r|\n)?\z/s);
        if ($raw =~ /([ \t]+)\z/) {
            my $trailing = $1;
            if (!($br_spaces >= 2 && $trailing eq (' ' x $br_spaces))) {
                my $start_byte = $offset + length($raw) - length($trailing);
                my $end_byte = $offset + length($raw);
                push @violations, [$start_byte, $end_byte];
            }
        }
        $offset += length($line);
    }

    my $delta = 0;
    for my $v (@violations) {
        my $cur_start = $v->[0] + $delta;
        my $cur_end = $v->[1] + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD009',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => '',
            reason      => 'trailing spaces',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta -= ($v->[1] - $v->[0]);
    }

    return {
        diagnostics => $self->assess(%args)->{diagnostics},
        action      => 'continue',
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD009 - Trailing spaces

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD009->new;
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

Report trailing ASCII spaces and tabs at every physical line end, including
code and front matter. The C<br-spaces> exception applies only to a suffix
consisting of exactly that many spaces when the value is at least two; a suffix
containing a tab is never exempt. Values zero or one disable the exception.

=head1 RULE METADATA

Rule ID: C<MD009>.

Alias: C<no-trailing-spaces>.

Tags: C<whitespace>.

=head1 PARAMETERS

C<br-spaces> (nonnegative integer; default 0) exempts a trailing suffix
of exactly that many ASCII spaces when the value is at least 2. Values 0 and 1
disable the exception.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Removes non-exempt trailing spaces and tabs outside fenced payloads through
L<Markdown::Tidy::Edit> objects against the current revision. Returns current
diagnostics and a C<continue> scheduler action. A prior C<check> call is
unnecessary; the engine calls this method only under C<fix>.

=head2 assess(document => $document, params => $params)

Return original-snapshot diagnostics with unavailable-correction explanations
for non-exempt trailing whitespace inside fenced payloads. Do not edit the
document. CLI report-only assessment uses this method when safe trims and
unavailable corrections occur together.

=head1 CORRECTION LIMITS

Preserve all bytes inside recognized fenced-code payloads, including quoted,
list-contained, and unclosed fences. Trailing whitespace may be significant,
as in a unified diff's whitespace-only context record. Non-exempt suffixes are
still reported with an unavailable correction under C<fix>; they keep the
result invalid. Fence opener and closer lines remain eligible for trimming.

With the default C<br-spaces> of 0, remove trailing ASCII spaces and tabs
outside fenced payloads, including two spaces used as a Markdown hard break.
Leave interior tabs to MD010; trimming a trailing tab needs no tab-stop
expansion. This explicitly
changes hard-break syntax; the check-only path still reports without editing. A
user can set C<--MD009-br-spaces=2> to retain two-space hard breaks. Line endings remain unchanged; MD047 separately controls their
normalization.

=head1 INTERNAL HELPERS

=head2 _payload_lines($document)

Return a hash reference keyed by physical line number for fenced payload
lines. Exclude fence opener and closer lines.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edit>

=cut
