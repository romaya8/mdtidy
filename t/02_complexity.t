use strict;
use warnings;
use Test::More;
use Time::HiRes qw(clock_gettime CLOCK_PROCESS_CPUTIME_ID);
use Markdown::Tidy::Document;
use Markdown::Tidy::Rule::MD013;
use Markdown::Tidy::Rule::MD034;
use Markdown::Tidy::Util::Span;
use Markdown::Tidy::Util::Heading;

# Guards against work proportional to lines x fences or lines x protected
# regions. Each section has one fence and one protected region, so both counts
# grow with length. Sizes differ 16x: linear work grows about 16x, quadratic
# work about 256x, and a quadratic part diluted by linear work stays above
# the limit of 50x. Process CPU time, best of 3, each run on a fresh document.
my ($small, $large) = (100, 1600);

sub document {
    my ($sections) = @_;
    my $md = "# Title\n\n";
    $md .= "## Section $_\n\nText" . join(" and", map {" `c$_`"} 1 .. 8) . ".\n\n```\ncode $_\n```\n\n"
        . "<!-- prettier-ignore-start -->\nkept $_\n<!-- prettier-ignore-end -->\n\n"
        for 1 .. $sections;
    return $md;
}

sub cpu {
    my ($md, $code) = @_;
    my $best;
    for (1 .. 3) {
        my $doc   = Markdown::Tidy::Document->new(bytes => $md);
        my $start = clock_gettime(CLOCK_PROCESS_CPUTIME_ID);
        $code->($doc);
        my $used = clock_gettime(CLOCK_PROCESS_CPUTIME_ID) - $start;
        $best = $used if !defined($best) || $used < $best;
    }
    return $best;
}

sub each_line {
    my ($doc, $query) = @_;
    my $lines = ($doc->bytes =~ tr/\n//);
    $query->($doc, $_) for 1 .. $lines;
}

my %work = (
    find_headings     => sub {Markdown::Tidy::Util::Heading::find_headings($_[0])},
    fenced_line_table => sub {Markdown::Tidy::Util::Span::is_fenced_line($_[0], 1)},
    code_span_scan    => sub {Markdown::Tidy::Util::Span::find_code_spans($_[0])},
    protected_lines   => sub {each_line($_[0], sub {$_[0]->is_protected_line($_[1])})},
);
my @md = map {document($_)} $small, $large;
for my $name (sort keys %work) {
    my ($s, $l) = map {cpu($_, $work{$name})} @md;
    $s = 0.001 if $s < 0.001;    # guard against a zero reading
    cmp_ok($l / $s, '<', 50, sprintf('%s scales linearly (%.4fs -> %.4fs)', $name, $s, $l));
}

my @unmatched = map {"Text with an unmatched ` opener.\n\n" x $_} $small, $large;
my ($short_scan, $long_scan) = map {cpu($_, $work{code_span_scan})} @unmatched;
cmp_ok($long_scan / ($short_scan || 0.001), '<', 50, 'isolated unmatched openers scale linearly');

my $md034 = Markdown::Tidy::Rule::MD034->new;
my @multiline = map {"Run `code\n" . ("http://example.org/in\n" x $_) . "end`\n"} $small, $large;
my ($short_check, $long_check) = map {cpu($_, sub {$md034->check(document => $_[0])})} @multiline;
cmp_ok($long_check / ($short_check || 0.001), '<', 50, 'masking a long span scales linearly');

# MD013 wraps around every multiline span of one paragraph or list item; the
# overlong first row makes the whole unit a correction candidate.
my $md013 = Markdown::Tidy::Rule::MD013->new;
my $long  = 'Overlong first row with enough words to exceed the limit.';
for my $unit (["$long\n", '', 'paragraph'], ["- $long\n", '  ', 'list item']) {
    my ($first, $indent, $name) = @$unit;
    my @units = map {$first . ("${indent}w `a\n${indent}b` w\n" x $_)} $small, $large;
    my ($short_wrap, $long_wrap) =
        map {cpu($_, sub {$md013->assess(document => $_[0], params => {'line-length' => 40})})} @units;
    cmp_ok($long_wrap / ($short_wrap || 0.001), '<', 50, "MD013 spans in one $name scale linearly");
}

# Guards against memory proportional to blocks x document size. Each size runs
# in a fresh perl, measuring the growth of peak RSS while building a Document.
# Sizes differ 4x: linear memory grows about 4x, quadratic about 16x.
SKIP: {
    skip 'peak RSS needs /proc/self/status', 1 unless -r '/proc/self/status';
    my $probe = <<'PERL';
use Markdown::Tidy::Document;
sub hwm {
    open my $f, '<', '/proc/self/status' or die $!;
    while (<$f>) {return $1 if /^VmHWM:\s+(\d+)/}
    die "no VmHWM\n";
}
my $md = join '', "# T\n\n", map {"Paragraph number $_ with some words in it.\n\n"} 1 .. $ARGV[0];
my $before = hwm();
my $doc = Markdown::Tidy::Document->new(bytes => $md);
print hwm() - $before;
PERL
    my ($s, $l) = map {
        open my $fh, '-|', $^X, (map {"-I$_"} grep {!ref} @INC), '-e', $probe, $_ or die $!;
        my $kb = <$fh>;
        close $fh or die "memory probe failed\n";
        $kb;
    } 500, 2000;
    cmp_ok($l / ($s > 1024 ? $s : 1024), '<', 8, "Document memory scales linearly (${s} KB -> ${l} KB)");
}

done_testing;
