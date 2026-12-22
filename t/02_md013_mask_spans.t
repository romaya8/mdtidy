use strict;
use warnings;
use utf8;
use Test::More;
use Markdown::Tidy::Rule::MD013;

# Span ranges are absolute document offsets; the unit starts at byte 10.
my $bytes = "a `b\nc` d\n";
my $mask  = \&Markdown::Tidy::Rule::MD013::_mask_spans;

my ($masked, $texts) = $mask->($bytes, 10, [[12, 17]]);
is($masked, "a \x{E000} d\n", 'a span inside the unit becomes one placeholder');
is_deeply($texts, ["`b\nc`"], 'the span text is returned for restoring');

is_deeply([$mask->($bytes, 10, [[9, 17]])],  [], 'a span starting before the unit is refused');
is_deeply([$mask->($bytes, 10, [[12, 21]])], [], 'a span ending after the unit is refused');

done_testing;
