package Markdown::Tidy::Rule::MD046;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::List;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD046',
        description           => 'Code block style',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['code-block-style'],
        tags                  => ['code'],
        parameters            => {
            'style' => {
                type    => 'enum',
                default => 'fenced',
                values  => [ 'fenced', 'indented', 'consistent' ]
            }
        },
    };
}

sub check {
    my ( $self, %args ) = @_;
    my $doc          = $args{document};
    my $params       = $args{params}    // {};
    my $target_style = $params->{style} // 'fenced';

    my $lines = Markdown::Tidy::Util::Bytes::lines( $doc->bytes );
    my @diagnostics;

    my @blocks;
    my $in_fence    = 0;
    my $fence_char  = '';
    my $fence_len   = 0;
    my $in_indented = 0;
    my $prev_blank  = 1;
    my @list_stack;

    for ( my $i = 0 ; $i < @$lines ; $i++ ) {
        my $line_no = $i + 1;
        if ($doc->is_protected_line($line_no)) {
            ($in_fence, $in_indented, $prev_blank) = (0, 0, 1);
            @list_stack = ();
            next;
        }
        my $raw     = $lines->[$i];
        $raw =~ s/\r?\n\z//;

        if ( !$in_fence ) {
            if ( $raw =~ /\A {0,3}(`{3,}|~{3,})/ ) {
                $in_indented = 0;
                $in_fence    = 1;
                $fence_char  = substr( $1, 0, 1 );
                $fence_len   = length($1);
                push @blocks, { type => 'fenced', line => $line_no };
                $prev_blank = 0;
                next;
            }

            my $expanded = Markdown::Tidy::Role::Base::_expanded($raw);

            if ( $expanded =~ /\A\s*\z/ ) {
                $prev_blank = 1;
                next;
            }

            # List item check
            if ( $expanded =~
                /\A((?:[ ]{0,3}>[ ]?)*)([ ]*)([*+-]|\d+[.)])(?:([ \t]+)(.*)|\z)/
                && !Markdown::Tidy::Util::List::is_numeric_prose($doc, $line_no, "$3")
              )
            {
                my ( $prefix, $indent, $marker, $spaces_after, $content ) =
                  ( $1, $2, $3, $4 // '', $5 // '' );
                my $indent_len   = length($indent);
                my $is_ordered   = ( $marker =~ /\A[*+-]\z/ ) ? 0        : 1;
                my $marker_width = $is_ordered ? ( length($marker) + 1 ) : 2;
                my $min_sub      = $indent_len + $marker_width;

   # At document root, 4+ spaces before a list marker is parsed as indented code
                if ( !@list_stack && $indent_len >= 4 && $prev_blank ) {
                    if ( !$in_indented ) {
                        $in_indented = 1;
                        push @blocks, { type => 'indented', line => $line_no };
                    }
                    $prev_blank = 0;
                    next;
                }

                $in_indented = 0;
                if ( !@list_stack ) {
                    push @list_stack,
                      { base => $indent_len, min_sub => $min_sub };
                }
                elsif ( $indent_len >= $list_stack[-1]{min_sub} ) {
                    push @list_stack,
                      { base => $indent_len, min_sub => $min_sub };
                }
                else {
                    while (@list_stack > 1
                        && $indent_len < $list_stack[-2]{min_sub} )
                    {
                        pop @list_stack;
                    }
                }
                $prev_blank = 0;
                next;
            }

            # Check if this line exits the list
            if ( $expanded =~ /\A(?:>[ ]*)*#/
                || ( $expanded =~ /\A\S/ && @list_stack ) )
            {
                @list_stack = ();
            }

            my ($indent) = ( $expanded =~ /\A( *)/ );
            my $indent_len = length( $indent // '' );

            if ( !@list_stack ) {
                if ( $indent_len >= 4 ) {
                    if ($in_indented) {

                        # continuing indented code
                    }
                    elsif ($prev_blank) {
                        $in_indented = 1;
                        push @blocks, { type => 'indented', line => $line_no };
                    }
                }
                else {
                    $in_indented = 0;
                }
            }
            else {
                if ( $indent_len < $list_stack[0]{base} ) {
                    @list_stack  = ();
                    $in_indented = 0;
                }
                else {
                    while (@list_stack > 1
                        && $indent_len < $list_stack[-1]{base} )
                    {
                        pop @list_stack;
                    }
                    my $needed_indent = $list_stack[-1]{min_sub} + 4;
                    if ( $indent_len >= $needed_indent ) {
                        if ($in_indented) {

                            # continuing indented code
                        }
                        elsif ($prev_blank) {
                            $in_indented = 1;
                            push @blocks,
                              { type => 'indented', line => $line_no };
                        }
                    }
                    else {
                        $in_indented = 0;
                    }
                }
            }

            $prev_blank = 0;
        }
        else {
            if ( $raw =~ /\A {0,3}\Q$fence_char\E{$fence_len,}\s*\z/ ) {
                $in_fence   = 0;
                $prev_blank = 1;
            }
        }
    }

    my $expected = $target_style eq 'consistent' ? undef : $target_style;

    for my $b (@blocks) {
        if ( !defined $expected ) {
            $expected = $b->{type};
        }
        elsif ( $b->{type} ne $expected ) {
            push @diagnostics,
              {
                rule       => 'MD046',
                line       => $b->{line},
                column     => 1,
                policy     => $self->default_policy,
                message    => 'Code block style',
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
    my ( $self, %args ) = @_;
    my $diagnostics = $self->check(%args);
    for my $d (@$diagnostics) {
        $d->{correction} = {
            status  => 'unavailable',
            message => 'Automatic repair is not available for code block style',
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

Markdown::Tidy::Rule::MD046 - Code block style

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD046->new;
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

Check fenced versus indented code blocks, using either an explicit style or
consistency within the document.

=head1 RULE METADATA

Rule ID: C<MD046>.

Alias: C<code-block-style>.

Tags: C<code>.

=head1 PARAMETERS

C<style> accepts C<fenced> (the default), C<indented>, or C<consistent>.
C<consistent> uses the first recognized code block's style.

=head1 METHODS

=head2 check(document => $document, params => $params)

Return diagnostics for the supplied document using the checks described above.
The document remains unchanged, and no edits or external output are produced.

=head2 tidy(document => $document, params => $params)

Return check diagnostics with C<unavailable> correction status and a
C<continue> scheduler action. The document remains unchanged because
automatic code-block conversion is unavailable.

=head1 CORRECTION LIMITS

Automatic conversion between fenced and indented code is unavailable.
The rule preserves code and reports mismatched styles.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
