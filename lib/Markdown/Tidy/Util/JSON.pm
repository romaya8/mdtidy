package Markdown::Tidy::Util::JSON;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP;

sub decode_strict {
    my ($text) = @_;
    my $parser = JSON::PP->new->allow_nonref;
    my $value  = $parser->decode($text);
    pos($text) = 0;
    _walk(\$text, $parser);
    return $value;
}

sub _walk {
    my ($text, $parser) = @_;
    $$text =~ /\G\s*/gc;
    if ($$text =~ /\G\{/gc) {
        my %keys;
        $$text =~ /\G\s*/gc;
        return if $$text =~ /\G\}/gc;
        while (1) {
            $$text =~ /\G\s*/gc;
            my $key_pos = pos($$text);
            $$text =~ /\G("(?:\\.|[^"\\])*")\s*:/gc or croak 'Invalid JSON object';
            my $key = $parser->decode($1);
            croak "Duplicate JSON member: $key at character offset $key_pos" if $keys{$key}++;
            _walk($text, $parser);
            $$text         =~ /\G\s*/gc;
            last if $$text =~ /\G\}/gc;
            $$text         =~ /\G,/gc or croak 'Invalid JSON separator';
        }
    }
    elsif ($$text =~ /\G\[/gc) {
        $$text =~ /\G\s*/gc;
        return if $$text =~ /\G\]/gc;
        while (1) {
            _walk($text, $parser);
            $$text         =~ /\G\s*/gc;
            last if $$text =~ /\G\]/gc;
            $$text         =~ /\G,/gc or croak 'Invalid JSON separator';
        }
    }
    else {
        $$text =~
            /\G(?:"(?:\\.|[^"\\])*"|true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)/gc
            or croak 'Invalid JSON value';
    }
}
1;

=head1 NAME

Markdown::Tidy::Util::JSON - strict JSON decoding with duplicate-key rejection

=head1 FUNCTIONS

=head2 decode_strict($text)

Decode Unicode JSON text with JSON::PP and reject repeated object members at
every nesting level. Escaped and literal spellings of the same decoded key are
duplicates. JSON::PP validates syntax and preserves JSON boolean types.

=head2 _walk($text_ref, $parser)

Internal traversal of already syntax-validated JSON. It tracks members per
object using decoded names; arrays and scalar values retain their parser types.

=cut
