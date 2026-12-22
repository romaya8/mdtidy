package Markdown::Tidy::Rule::MD032;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Util::Bytes;
use Markdown::Tidy::Util::Heading;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD032',
        description           => 'Lists should be surrounded by blank lines',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => ['blanks-around-lists'],
        tags                  => ['bullet', 'ul', 'ol', 'blank_lines'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $doc = $args{document};
    my $lines = Markdown::Tidy::Util::Bytes::lines($doc->bytes);

    # Identify front-matter line range
    my $fm_end_line = Markdown::Tidy::Util::Heading::front_matter_end_line($doc);

    my @errors;
    my $in_list = 0;
    my $in_code = 0;
    my $in_comment = 0;
    my $fence = undef;
    my $prev_line = '';
    my $line_no = 0;

    for my $line (@$lines) {
        $line_no++;
        if ($doc->is_protected_line($line_no)) {
            ($in_list, $in_code, $in_comment, $fence, $prev_line) = (0, 0, 0, undef, '');
            next;
        }
        (my $text = $line) =~ s/(?:\r\n|\r|\n)\z//;
        (my $stripped = $text) =~ s/\A\s+//;
        $stripped =~ s/\s+\z//;

        if ($line_no <= $fm_end_line) {
            $prev_line = $text;
            next;
        }

        if ($stripped eq '{:toc}') {
            $prev_line = $text;
            next;
        }

        # Track HTML comments
        if (!$in_comment && $text =~ /<!--/ && $text !~ /-->/) {
            $in_comment = 1;
        }
        elsif ($in_comment && $text =~ /-->/) {
            $in_comment = 0;
            $prev_line = '';
            next;
        }

        if (!$in_code && !$in_comment) {
            my $list_marker = ($stripped =~ /\A([*+-]|\d+\.)\s/);
            if ($list_marker && !$in_list && $prev_line !~ /\A($|\s)/) {
                push @errors, $line_no;
            }
            elsif (!$list_marker && $in_list && $text !~ /\A($|\s)/) {
                push @errors, $line_no - 1;
            }
            $in_list = $list_marker ? 1 : 0;
        }

        if ($stripped =~ /\A(`{3,}|~{3,})/) {
            my $matched_fence = $1;
            if (!$in_code) {
                $fence = $matched_fence;
                $in_code = 1;
                $in_list = 0;
            }
            elsif (substr($matched_fence, 0, length($fence)) eq $fence) {
                $fence = undef;
                $in_code = 0;
                $in_list = 0;
            }
        }

        $prev_line = $text;
    }

    my %seen;
    my @diagnostics;
    for my $ln (@errors) {
        next if $seen{$ln}++;
        push @diagnostics, {
            rule       => 'MD032',
            line       => $ln,
            column     => 1,
            policy     => $self->default_policy,
            message    => 'Lists should be surrounded by blank lines',
            correction => {
                status  => 'not-requested',
                message => undef,
            },
        };
    }

    return [sort { $a->{line} <=> $b->{line} } @diagnostics];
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
                message => 'Automatic repair is unavailable; surrounding lists with blank lines requires manual review.',
            },
        };
    }
    return {
        action      => 'continue',
        diagnostics => \@tidy_diagnostics,
    };
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD032 - Lists should be surrounded by blank lines

=head1 SYNOPSIS

    my $rule = Markdown::Tidy::Rule::MD032->new;
    my $diagnostics = $rule->check(document => $doc);

=head1 DESCRIPTION

Checks blank-line separation before and after lists using line-based
recognition of C<*>, C<+>, C<->, and numeric C<1.> markers followed by whitespace.
Indented adjacent content is accepted without a separator. The check skips
initial YAML front matter, fenced-code contents, multi-line HTML comments, and
C<{:toc}> lines. Automatic separator insertion is unavailable.

=head1 SEE ALSO

L<Markdown::Tidy>

=cut
