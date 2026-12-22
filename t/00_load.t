use strict;
use warnings;
use Test::More tests => 4;

use_ok('Markdown::Tidy');
is($Markdown::Tidy::VERSION, '0.001', 'distribution version comes from the main module');
is(Markdown::Tidy->version, '0.001', 'version class method');
is(
    Markdown::Tidy->new(config => Markdown::Tidy::Config->new(noprofile => 1)->resolve)->version,
    '0.001',
    'version instance method'
);
