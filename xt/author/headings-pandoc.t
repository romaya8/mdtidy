#!perl
# Compares the shared heading search with pandoc on every combination of two
# lines before a possible underline or heading.
use strict; use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Markdown::Tidy::Document;
use Markdown::Tidy::Util::Heading;

plan skip_all => 'pandoc is required'
    unless grep {-x "$_/pandoc"} split /:/, $ENV{PATH};

my @before = ('text', '', '- item', '2. item', '> quote', '***', '- - -', '---', '--', '===',
    '# H', '#x', '    four', '<div>', '</div>', '<b>x</b>', '<!-- c -->', '<pre>x</pre>');
my @last = ('===', '--', '---', '# T', '  ===', '    ===', '    # T');
my @case;
for my $first (@before) {
    for my $second (@before) {
        # The search leaves out headings indented by four columns in a list item.
        my $in_item = grep {/\A(?:-|2\.) /} $first, $second;
        push @case, map {[$first, $second, $_]} grep {!($in_item && /\A {4}/)} @last;
    }
}

# A paragraph and a rule line at column 1 close every list, quote and HTML block.
my $markdown = join '', map {join "\n", 'start', '', @$_, '', 'end', '', '***', '', ''} @case;
my $dir = tempdir(CLEANUP => 1);
open my $out, '>', "$dir/in.md" or die $!;
print {$out} $markdown;
close $out or die $!;

open my $html, '-|', "pandoc -f commonmark+sourcepos -t html --wrap=none < $dir/in.md 2>/dev/null" or die $!;
# Pandoc gives the start of a paragraph, mdtidy its last line, so compare the
# levels found in each case. Every case has ten lines.
my (@expected, @found);
while (<$html>) {
    push @{$expected[($2 - 1) / 10]}, $1 while /<h([1-6])[^>]*data-pos="([0-9]+):/g;
}
close $html or die "pandoc failed: $?";
cmp_ok scalar(grep {$_} @expected), '>', 500, 'pandoc found headings';

my $doc = Markdown::Tidy::Document->new(bytes => $markdown);
push @{$found[($_->{line} - 1) / 10]}, $_->{level} for @{Markdown::Tidy::Util::Heading::find_headings($doc)};
my @differ;
for my $i (0 .. $#case) {
    my ($want, $got) = map {join ',', @{$_ // []}} $expected[$i], $found[$i];
    push @differ, "pandoc [$want], mdtidy [$got]: " . join ' | ', @{$case[$i]} if $want ne $got;
}
is scalar(@differ), 0, 'the heading search agrees with pandoc'
    or diag join "\n", @differ[0 .. ($#differ > 39 ? 39 : $#differ)];

done_testing;
