use strict;
use warnings;
use Test::More;
use Markdown::Tidy::Util::JSON;

for my $text ('{"check":[],"check":[]}', '{"x":{"a":1,"a":2}}', '{"x":[{"a":1,"\\u0061":2}]}') {
    eval {Markdown::Tidy::Util::JSON::decode_strict($text)};
    like($@, qr/Duplicate/, 'strict JSON rejects duplicate members, including escaped keys');
}
done_testing;
