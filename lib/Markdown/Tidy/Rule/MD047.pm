package Markdown::Tidy::Rule::MD047;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Edit;
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD047',
        description           => 'File should end with a single newline character',
        implementation_status => 'ready',
        default_policy        => 'fix',
        aliases               => ['single-trailing-newline'],
        tags                  => ['blank_lines'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $bytes = $doc->bytes;
    return [] if length($bytes) == 0;

    my $lines = Markdown::Tidy::Util::Bytes::lines($bytes);
    my @diagnostics;

    # 1. Check for CRLF or CR line endings
    for my $i (0 .. $#$lines) {
        my $line = $lines->[$i];
        my $line_no = $i + 1;
        if ($line =~ /\r\n\z/) {
            my ($content) = ($line =~ /\A(.*?)\r\n\z/s);
            my $col = length(decode('UTF-8', $content, FB_CROAK)) + 1;
            push @diagnostics, {
                rule       => 'MD047',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'File should end with a single newline character.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
        elsif ($line =~ /\r\z/) {
            my ($content) = ($line =~ /\A(.*?)\r\z/s);
            my $col = length(decode('UTF-8', $content, FB_CROAK)) + 1;
            push @diagnostics, {
                rule       => 'MD047',
                line       => $line_no,
                column     => $col,
                policy     => $self->default_policy,
                message    => 'File should end with a single newline character.',
                correction => {
                    status  => 'not-requested',
                    message => undef,
                },
            };
        }
    }

    # 2. Check end of file
    my $last = $lines->[-1];
    if ($last !~ /[\r\n]\z/) {
        my $col = length(decode('UTF-8', $last, FB_CROAK)) + 1;
        push @diagnostics, {
            rule       => 'MD047',
            line       => scalar(@$lines),
            column     => $col,
            policy     => $self->default_policy,
            message    => 'File should end with a single newline character.',
            correction => {
                status  => 'not-requested',
                message => undef,
            },
        };
    }
    else {
        # Check for multiple trailing newlines
        my $last_idx = $#$lines;
        my @trailing_blank_lines;
        while ($last_idx > 0 && $lines->[$last_idx] =~ /\A[ \t]*(?:\r\n|\r|\n)\z/) {
            unshift @trailing_blank_lines, $last_idx + 1;
            --$last_idx;
        }
        for my $lno (@trailing_blank_lines) {
            push @diagnostics, {
                rule       => 'MD047',
                line       => $lno,
                column     => 1,
                policy     => $self->default_policy,
                message    => 'File should end with a single newline character.',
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
    my $doc = $args{document};
    my $bytes = $doc->bytes;
    return { diagnostics => [], action => 'continue' } if length($bytes) == 0;

    my $lines = Markdown::Tidy::Util::Bytes::lines($bytes);
    my $diagnostics = $self->check(%args);
    return { diagnostics => [], action => 'continue' } unless @$diagnostics;

    # Check unclosed fence with trailing blank lines
    my $last_idx = $#$lines;
    my $has_trailing_blanks = ($last_idx > 0 && $lines->[$last_idx] =~ /\A[ \t]*(?:\r\n|\r|\n)\z/);
    if ($has_trailing_blanks) {
        my $fences = $doc->fences;
        my $has_unclosed = grep { !defined($_->{closer_span}) } @$fences;
        if ($has_unclosed) {
            my @tidy_diagnostics;
            for my $d (@$diagnostics) {
                push @tidy_diagnostics, {
                    %$d,
                    correction => {
                        status  => 'unavailable',
                        message => 'Automatic repair is unavailable; trimming trailing blank lines in an unclosed fence could remove code content.',
                    },
                };
            }
            return {
                diagnostics => \@tidy_diagnostics,
                action      => 'continue',
            };
        }
    }

    # Collect edit operations
    my @edits;
    my $offset = 0;
    # 1. Line ending normalizations
    for my $i (0 .. $#$lines) {
        my $line = $lines->[$i];
        my $len = length($line);
        if ($line =~ /\r\n\z/) {
            my ($content) = ($line =~ /\A(.*?)\r\n\z/s);
            push @edits, {
                start       => $offset + length($content),
                end         => $offset + $len,
                replacement => "\n",
            };
        }
        elsif ($line =~ /\r\z/) {
            my ($content) = ($line =~ /\A(.*?)\r\z/s);
            push @edits, {
                start       => $offset + length($content),
                end         => $offset + $len,
                replacement => "\n",
            };
        }
        $offset += $len;
    }

    # 2. Missing newline or trailing blanks
    my $last = $lines->[-1];
    if ($last !~ /[\r\n]\z/) {
        push @edits, {
            start       => length($bytes),
            end         => length($bytes),
            replacement => "\n",
        };
    }
    else {
        my $cur_idx = $#$lines;
        my $cur_offset = length($bytes);
        my @blank_ranges;
        while ($cur_idx > 0 && $lines->[$cur_idx] =~ /\A[ \t]*(?:\r\n|\r|\n)\z/) {
            my $llen = length($lines->[$cur_idx]);
            unshift @blank_ranges, {
                start       => $cur_offset - $llen,
                end         => $cur_offset,
                replacement => '',
            };
            $cur_offset -= $llen;
            --$cur_idx;
        }
        push @edits, @blank_ranges;
    }

    my $delta = 0;
    for my $e (@edits) {
        my $cur_start = $e->{start} + $delta;
        my $cur_end   = $e->{end} + $delta;
        my $edit = Markdown::Tidy::Edit->new(
            rule_id     => 'MD047',
            revision    => $doc->revision,
            start_byte  => $cur_start,
            end_byte    => $cur_end,
            replacement => $e->{replacement},
            reason      => 'single trailing newline',
        );
        next unless $doc->can_edit($edit);
        $doc->apply_edit($edit);
        $delta += length($e->{replacement}) - ($e->{end} - $e->{start});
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

Markdown::Tidy::Rule::MD047 - File should end with a single newline character

=head1 SYNOPSIS

Interface called by the engine:

    my $rule = Markdown::Tidy::Rule::MD047->new;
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

Check that every line ends with Unix LF rather than CRLF or CR, and that a
nonempty file ends with exactly one LF. An empty file is valid and unchanged.

=head1 RULE METADATA

Rule ID: C<MD047>.

Alias: C<single-trailing-newline>.

Tags: C<blank_lines>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Normalizes line endings and the end-of-file newline through
L<Markdown::Tidy::Edit> objects against the current revision, subject to the
unclosed-fence limit below. Returns diagnostics and a C<continue> scheduler
action. A prior C<check> call is unnecessary; the engine calls this method only
under C<fix>.

=head1 CORRECTION LIMITS

Replace CRLF and CR terminators with LF, append a missing final newline, and
remove extra terminated blank lines at EOF while retaining at least one physical
line. Blank lines may contain ASCII spaces or tabs. An empty file remains empty.

If trailing blank lines coexist with an unclosed fence, all MD047 corrections
are unavailable for that pass, including line-ending normalization. The document
remains unchanged because trimming could remove code content. MD047 defaults
to C<fix>; check-only runs still report without editing.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
