package Markdown::Tidy::Util::Schema;
use strict;
use warnings;
use Carp qw(croak);

sub validate {
    my ($s, $v, $where, $default) = @_;
    my $type = $s->{type};
    croak "Invalid value at $where" if !defined($v) || (ref($v) && !$default);
    if ($type eq 'boolean') {
        return $v ? 1 : 0 if $default && !ref($v) && $v =~ /\A[01]\z/;
        return 1          if $v eq 'true';
        return 0          if $v eq 'false';
    }
    elsif ($type eq 'integer') {
        return 0 + $v
            if !ref($v)
            && $v =~ /\A[0-9]+\z/
            && (!defined($s->{min}) || $v >= $s->{min})
            && (!defined($s->{max}) || $v <= $s->{max});
    }
    elsif ($type eq 'enum') {
        return $v if grep {$v eq $_} @{$s->{values}};
    }
    elsif ($type eq 'string') {
        return $v unless ref($v);
    }
    elsif ($type eq 'pattern') {
        return $v if $v eq 'none';
        croak "Invalid pattern at $where: code constructs forbidden"
            if $v =~ /\(\?\??\s*\{|\(\*[^)]*\{/;
        eval {qr/$v/};
        croak "Invalid pattern at $where: $@" if $@;
        return $v;
    }
    elsif ($type eq 'thematic-break') {
        return $v
            if $v eq 'consistent'
            || $v =~ /\A {0,3}(?:\*(?:[\t ]*\*){2,}|-(?:[\t ]*-){2,}|_(?:[\t ]*_){2,})[\t ]*\z/;
    }
    elsif ($type eq 'elements' || $type eq 'languages') {
        my @values = $default && ref($v) eq 'ARRAY' ? @$v : length($v) ? split(/,/, $v, -1) : ();
        my %seen;
        for (@values) {
            s/\A[\t\r\n ]+|[\t\r\n ]+\z//g;
            $_ = lc $_                     if $type eq 'elements';
            croak "Invalid list at $where" if $type eq 'elements' && !/\A[a-z][a-z0-9-]*\z/;
        }
        if ($type eq 'languages') {
            for my $value (@values) {
                croak "Invalid language at $where" unless grep {$value eq $_} @{$s->{values}};
                croak "Invalid repeated language at $where" if $seen{$value}++;
            }
            return [grep {$seen{$_}} @{$s->{values}}];
        }
        return \@values;
    }
    croak "Invalid $type value at $where";
}

1;

=head1 NAME

Markdown::Tidy::Util::Schema - shared rule parameter validation

=head1 FUNCTIONS

=head2 validate($schema, $value, $source, $is_default)

Validate a parameter and return its canonical value. Supports booleans,
bounded ASCII integers, enums, strings, safe pattern syntax, HTML element
lists, thematic-break spelling and rule-specific language sets. Code-capable
patterns and malformed values throw with the source label.

Explicit values use the profile string grammar. When C<$is_default> is true,
boolean defaults may be numeric and list defaults may be array references.
Returned list values are copied rather than exposing metadata storage.

=cut
