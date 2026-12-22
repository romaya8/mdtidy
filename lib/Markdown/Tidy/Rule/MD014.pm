package Markdown::Tidy::Rule::MD014;
use Moose;
use namespace::autoclean;
use Encode qw(decode FB_CROAK);
use Markdown::Tidy::Util::Bytes;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD014',
        description           => 'Dollar signs used before commands without showing output',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['commands-show-output'],
        tags                  => ['code'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);
    my @diagnostics;

    my @blocks;
    my $in_fence = 0;
    my $fence_char = '';
    my $fence_len = 0;
    my $current_fence_block = [];
    my $current_indented_block = [];

    for (my $i = 0; $i < @$lines; $i++) {
        my $line_no = $i + 1;
        if ($doc->is_protected_line($line_no)) {
            push @blocks, $current_indented_block if @$current_indented_block;
            push @blocks, $current_fence_block if @$current_fence_block;
            $current_indented_block = [];
            $current_fence_block = [];
            $in_fence = 0;
            next;
        }
        my $raw = $lines->[$i];
        $raw =~ s/\r?\n\z//;

        if (!$in_fence) {
            if ($raw =~ /\A {0,3}(`{3,}|~{3,})/) {
                if (@$current_indented_block) {
                    push @blocks, $current_indented_block;
                    $current_indented_block = [];
                }
                $in_fence = 1;
                $fence_char = substr($1, 0, 1);
                $fence_len = length($1);
                $current_fence_block = [];
                next;
            }

            # Check for indented line
            if ($raw =~ /\A(?: {4,}|\t)/) {
                push @$current_indented_block, { line_no => $line_no, text => $raw };
            }
            elsif ($raw =~ /\A\s*\z/) {
                # blank line within indented block
                if (@$current_indented_block) {
                    push @$current_indented_block, { line_no => $line_no, text => $raw };
                }
            }
            else {
                if (@$current_indented_block) {
                    push @blocks, $current_indented_block;
                    $current_indented_block = [];
                }
            }
        }
        else {
            if ($raw =~ /\A {0,3}\Q$fence_char\E{$fence_len,}\s*\z/) {
                $in_fence = 0;
                push @blocks, $current_fence_block if @$current_fence_block;
                $current_fence_block = [];
                next;
            }
            push @$current_fence_block, { line_no => $line_no, text => $raw };
        }
    }
    if (@$current_indented_block) {
        push @blocks, $current_indented_block;
    }
    if (@$current_fence_block) {
        push @blocks, $current_fence_block;
    }

    for my $block (@blocks) {
        my @non_blank = grep { $_->{text} =~ /\S/ } @$block;
        next unless @non_blank;

        my @dollar_lines = grep { $_->{text} =~ /\A\s*\$\s/ } @non_blank;
        if (@dollar_lines == @non_blank) {
            for my $l (@dollar_lines) {
                my ($prefix) = ($l->{text} =~ /\A(\s*)\$/);
                push @diagnostics, {
                    rule       => 'MD014',
                    line       => $l->{line_no},
                    column     => length($prefix) + 1,
                    policy     => $self->default_policy,
                    message    => 'Dollar signs used before commands without showing output',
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
            message => 'Automatic repair is not available for commands without output',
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

Markdown::Tidy::Rule::MD014 - Dollar signs used before commands without showing output

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD014->new;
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

Inspect fenced and indented code blocks for dollar-sign prompts. If every
nonblank line in a block begins with a dollar prompt (C<$> followed by
whitespace, after optional leading spaces), report each such line. A block with
any other nonblank line is exempt. Fences use backticks or tildes with up to
three leading spaces; indented blocks begin with at least four spaces or a tab.

=head1 RULE METADATA

Rule ID: C<MD014>.

Alias: C<commands-show-output>.

Tags: C<code>.

=head1 PARAMETERS

This rule accepts no parameters.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
automatic prompt removal is unavailable.

=head1 CORRECTION LIMITS

Automatic prompt removal is unavailable. Dollar signs remain unchanged;
review the example to distinguish shell prompts from code.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
