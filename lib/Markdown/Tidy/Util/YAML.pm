package Markdown::Tidy::Util::YAML;
use strict;
use warnings;
use utf8;
use Carp qw(croak);
use YAML::PP;
use YAML::PP::Parser;

sub decode_strict {
    my ($yaml_text) = @_;
    return ({}, undef) unless defined $yaml_text && length($yaml_text);

    my ($docs, @stack, $error);
    my $parser = YAML::PP::Parser->new(
        receiver => sub {
            my ($self, $name, $info) = @_;
            return if $error;

            if ($name eq 'document_start_event') {
                $docs++;
                if ($docs > 1) {
                    $error = {
                        message => 'Multiple documents are rejected.',
                        line    => $self->lexer->line,
                        column  => 1,
                    };
                    return;
                }
            }
            if ($name eq 'alias_event') {
                $error = {
                    message => 'YAML aliases are rejected.',
                    line    => $self->lexer->line,
                    column  => 1,
                };
                return;
            }
            if (defined $info->{anchor}) {
                $error = {
                    message => 'YAML anchors are rejected.',
                    line    => $self->lexer->line,
                    column  => 1,
                };
                return;
            }
            if (defined $info->{tag}) {
                $error = {
                    message => 'YAML tags are rejected.',
                    line    => $self->lexer->line,
                    column  => 1,
                };
                return;
            }
            if ($name eq 'mapping_start_event') {
                push @stack, {keys => {}, is_key => 1};
            }
            elsif ($name eq 'mapping_end_event') {
                pop @stack;
            }
            elsif ($name eq 'scalar_event') {
                if (@stack && $stack[-1]{is_key}) {
                    my $key = $info->{value};
                    if ($stack[-1]{keys}{$key}++) {
                        $error = {
                            message => "Duplicate key '$key' rejected.",
                            line    => $self->lexer->line,
                            column  => 1,
                        };
                        return;
                    }
                    $stack[-1]{is_key} = 0;
                }
                elsif (@stack && !$stack[-1]{is_key}) {
                    $stack[-1]{is_key} = 1;
                }
            }
        }
    );

    eval { $parser->parse_string($yaml_text) };
    if ($@) {
        my $err = $@;
        my ($line) = $err =~ /line\s+([0-9]+)/i;
        $error ||= {
            message => "YAML syntax error: $err",
            line    => $line // 1,
            column  => 1,
        };
    }
    return (undef, $error) if $error;

    my $data;
    my $yp = YAML::PP->new;
    my $ok = eval { $data = $yp->load_string($yaml_text); 1 };
    if (!$ok) {
        my $err = $@;
        my ($line) = $err =~ /line\s+([0-9]+)/i;
        return (undef, {
            message => "YAML decode error: $err",
            line    => $line // 1,
            column  => 1,
        });
    }

    return ($data, undef);
}

1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Util::YAML - safe YAML data parser with strict guards

=head1 DESCRIPTION

Safe YAML loading using L<YAML::PP>. Rejects tags, anchors, aliases,
multiple documents, and duplicate mapping keys with line and column reporting.

=head1 FUNCTIONS

=head2 decode_strict($yaml_string)

Parse C<$yaml_string> safely. Returns a two-element list C<($data, $error)>.
On success, C<$data> contains the decoded structure and C<$error> is C<undef>.
On failure, C<$data> is C<undef> and C<$error> is a hash reference with
C<message>, C<line>, and C<column>.

=cut

