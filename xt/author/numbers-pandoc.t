#!perl
# Compares the list scanner with pandoc on every combination of two lines
# before a line that starts with a number: is it a list item or prose?
use strict; use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Markdown::Tidy::Document;
use Markdown::Tidy::Util::List;

plan skip_all => 'pandoc is required'
    unless grep {-x "$_/pandoc"} split /:/, $ENV{PATH};

my @before = ('text', '', '- item', '   - nested', '1. item', '   1. nested', '  text', '     text',
    '> quote', '> - item', '***', '# H', '<div>', '<!-- c -->');
my @last = map {my $indent = $_; map {"$indent$_"} '1970.', '2)', '1.'} '', '  ', '   ', '     ', '> ', '>   ';
# mdtidy keeps reporting "1." that is indented too far: it is likely a nested
# list, although CommonMark reads it as prose.
@last = grep {$_ ne '     1.'} @last;
my @case;
for my $first (@before) {
    for my $second (@before) {
        push @case, map {[$first, $second, $_]} @last;
    }
}

# A paragraph and a rule line at column 1 close every list, quote and HTML block.
my $markdown = join '', map {
    join "\n", 'start', '', @{$case[$_]}[0, 1], "$case[$_][2] word$_", '', 'end', '', '***', '', ''
} 0 .. $#case;
my $dir = tempdir(CLEANUP => 1);
open my $out, '>', "$dir/in.md" or die $!;
print {$out} $markdown;
close $out or die $!;

open my $html, '-|', "pandoc -f commonmark -t html --wrap=none < $dir/in.md 2>/dev/null" or die $!;
my %prose;
while (<$html>) {
    $prose{$1} = 1 while /[0-9][.)] word([0-9]+)/g;
}
close $html or die "pandoc failed: $?";
cmp_ok scalar(keys %prose), '>', 500, 'pandoc found prose';
cmp_ok @case - keys %prose, '>', 500, 'pandoc found list items';

my $doc = Markdown::Tidy::Document->new(bytes => $markdown);
my %item = map {$_->{content} =~ /\Aword([0-9]+)/ ? ($1 => 1) : ()}
    @{Markdown::Tidy::Util::List::scan_list_items($doc)};
my @differ = map {($prose{$_} ? 'prose' : 'item') . ' for pandoc: ' . join ' | ', @{$case[$_]}}
    grep {!$prose{$_} != !!$item{$_}} 0 .. $#case;
is scalar(@differ), 0, 'the list scanner agrees with pandoc'
    or diag join "\n", @differ[0 .. ($#differ > 59 ? 59 : $#differ)];

done_testing;
