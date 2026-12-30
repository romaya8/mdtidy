#!perl
# Compares MD036 and MD037 with pandoc: a line that starts with a list marker
# or is a thematic break must not be reported as emphasis from that marker on.
use strict; use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Markdown::Tidy::Document;
use Markdown::Tidy::Rule::MD036;
use Markdown::Tidy::Rule::MD037;

plan skip_all => 'pandoc is required'
    unless grep {-x "$_/pandoc"} split /:/, $ENV{PATH};

srand 7;
my @token = ('*', '*', '**', '_', '__', '-', ' ', ' ', ' ', 'b', 'c');
my @line;
while (@line < 2000) {
    my $line = join '', map {$token[rand @token]} 1 .. 2 + int rand 7;
    push @line, $line if $line =~ /\A[*_]/ && $line !~ /\s\z/;
}

# Plain text between the lines keeps each one a block of its own.
my $markdown = join '', map {"text\n\n$_\n\n"} @line;
my $dir = tempdir(CLEANUP => 1);
open my $out, '>', "$dir/in.md" or die $!;
print {$out} $markdown;
close $out or die $!;

open my $html, '-|', "pandoc -f commonmark+sourcepos -t html --wrap=none < $dir/in.md 2>/dev/null" or die $!;
my (%block, $pos);
while (<$html>) {
    $pos = $1 if /<div data-pos="([0-9]+):1-/;
    $block{$pos} //= $1 if defined $pos && /\A<(ul|hr)\b/;
}
close $html or die "pandoc failed: $?";
cmp_ok scalar(keys %block), '>', 100, 'pandoc found list items and thematic breaks';

my $doc = Markdown::Tidy::Document->new(bytes => $markdown);
my @text = split /\n/, $markdown;
for my $class (qw(Markdown::Tidy::Rule::MD036 Markdown::Tidy::Rule::MD037)) {
    my @wrong = map {"$_->{line}: $text[$_->{line} - 1]"}
        grep {$block{$_->{line}} && $_->{column} == 1}
        @{$class->new->check(document => $doc, params => {})};
    is scalar(@wrong), 0, "$class reports no list marker or thematic break"
        or diag join "\n", @wrong[0 .. ($#wrong > 9 ? 9 : $#wrong)];
}

# Two lines directly before the emphasis: MD036 must report it exactly when
# pandoc reads it as a paragraph of its own. Indented lines only follow text,
# because after anything else they are code, which MD036 does not recognize.
my @before = ('text', '', '- item', '> quote', '***', '- - -', '---', '--', '===', '# H', '#', '#x');
my @pair = ((map {my $first = $_; map {[$first, $_]} @before} @before),
    map {['text', "    $_"]} '***', '# H', '===');
$markdown = join '', map {join "\n", 'text', '', @$_, '**b**', '', ''} @pair;
open $out, '>', "$dir/before.md" or die $!;
print {$out} $markdown;
close $out or die $!;

open $html, '-|', "pandoc -f commonmark+sourcepos -t html --wrap=none < $dir/before.md 2>/dev/null" or die $!;
my %paragraph;
undef $pos;
while (<$html>) {
    $pos = $1 if /data-pos="([0-9]+):[0-9]+-/;
    $paragraph{$pos} = 1 if m{<p>(?:<span[^>]*>)?<strong[^>]*>(?:<span[^>]*>)?b(?:</span>)?</strong>(?:</span>)?</p>};
}
close $html or die "pandoc failed: $?";
cmp_ok scalar(keys %paragraph), '>', 50, 'pandoc found paragraphs of only emphasis';

my %reported = map {$_->{line} => 1} @{Markdown::Tidy::Rule::MD036->new->check(
    document => Markdown::Tidy::Document->new(bytes => $markdown), params => {})};
@text = split /\n/, $markdown;
my @differ = map {($paragraph{$_} ? 'missed' : 'wrong') . " $_: " . join ' | ', @text[$_ - 3 .. $_ - 1]}
    sort {$a <=> $b} grep {!$paragraph{$_} != !$reported{$_}} keys %{{%paragraph, %reported}};
is scalar(@differ), 0, 'MD036 agrees with pandoc about the lines before the emphasis'
    or diag join "\n", @differ[0 .. ($#differ > 19 ? 19 : $#differ)];

done_testing;
