use strict;
use warnings;
use utf8;
use Test::More;
use Monkey::Patch::Action qw(patch_package);
use File::Temp            qw(tempdir);
use File::Path            qw(make_path);
use IO::Any;
use IO::String;
use Encode qw(encode);
use lib 't/lib';
use Path::Tiny qw(path);
use Markdown::Tidy;
use Markdown::Tidy::Test::Rules;
use Markdown::Tidy::Edit;

sub formatter {
    Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            argv      => ['--all=off']
        )->resolve
    );
}
subtest 'lazy independent configuration and cached discovery' => sub {
    my $builds        = 0;
    my $original      = Markdown::Tidy::Rules->can('_build_catalog');
    my $catalog_patch = patch_package('Markdown::Tidy::Rules', '_build_catalog', 'replace',
        sub {++$builds; $original->(@_)});
    local $ENV{MDTIDY} = '/does/not/exist';
    my $a = eval {Markdown::Tidy->new};
    ok($a, 'constructor is lazy even with bad ambient profile');
    is($builds, 0, 'no discovery on construction');
    eval {$a->check(source => \'text')};
    like($@, qr/MDTIDY/, 'profile resolves on first operation');
    my $b      = formatter();
    my $before = $builds;
    $b->check(source => \'one');
    $b->check(source => \'two');
    is($builds, $before, 'catalog cached between calls');
    eval {Markdown::Tidy->new(config => {})};
    ok($@, 'reject invalid effective configuration');
    eval {Markdown::Tidy->new(unknown => 1)};
    ok($@, 'reject unknown constructor options');
};
subtest 'supported forms, UTF-8 encoding and aliases' => sub {
    my $api = formatter();
    my $dir = tempdir(CLEANUP => 1);
    make_path("$dir/sub");
    IO::Any->spew(["$dir/in.md"], "bytes\r\n");
    for my $source ("$dir/in.md", [$dir, 'in.md'], "file://$dir/in.md") {
        my $r = $api->check(source => $source);
        is($r->output, "bytes\r\n", 'file form');
    }
    my $text = "Öl 🐧\r\n";
    my $r    = eval {$api->check(source => \$text)};
    ok($r && !$r->incomplete, 'Perl characters encoded before gate') or diag $@;
    is($r ? $r->output : undef, encode('UTF-8', $text), 'Result always UTF-8 bytes');
    is($text,                   "Öl 🐧\r\n",             'caller character string not consumed');
    my $same = 'same';
    $api->tidy(source => \$same, destination => \$same);
    is($same, 'same', 'same scalar source/destination');
    my $file = $api->tidy(source => ["$dir/in.md"], destination => "file://$dir/in.md");
    is($file->output, IO::Any->slurp(["$dir/in.md"]), 'same file snapshot/write');

    for my $source ('', "a\nb\n", '{literal}') {
        is($api->check(source => $source)->output, $source, 'IO::Any literal heuristic retained');
    }
    my $seen;
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {
            my ($self, %a) = @_;
            $seen = [$a{document}->source_path, $a{document}->source_dir];
            [];
        }
    );
    my $context = Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            registry  => Markdown::Tidy::Test::Rules->new(test_rules => [$rule]),
            argv      => ['--MD001=warn']
        )->resolve
    );
    $context->check(source => "$dir/sub/../in.md");
    is_deeply($seen, ["$dir/in.md", $dir], 'lexically normalized source context');
    $context->check(source => \'anonymous');
    is_deeply($seen, [undef, undef], 'no anonymous directory inferred');
};
subtest 'reject streams and invalid paths before touching them' => sub {
    my $api = formatter();
    my $io  = IO::String->new('stream');
    for my $value ($io, *STDIN{IO}, {}, [], ['a', {}], 'https://example.invalid/test') {
        eval {$api->check(source => $value)};
        like($@, qr/Usage:/, 'unsupported source');
    }
    is($io->tell, 0, 'stream not consumed');
    my $source = 'text';
    for my $value ($io, *STDOUT{IO}, 'https://example.invalid/out', []) {
        eval {$api->tidy(source => \$source, destination => $value)};
        like($@, qr/Usage:/, 'unsupported destination');
    }
};
subtest 'atomic file safety, permissions and write failures' => sub {
    my $api = formatter();
    my $dir = tempdir(CLEANUP => 1);
    IO::Any->spew(["$dir/out"], 'sentinel');
    chmod 0640, "$dir/out" or die $!;
    $api->tidy(source => \'new', destination => ["$dir/out"]);
    is((stat "$dir/out")[2] & 07777, 0640, 'preserve existing destination permission bits');
    eval {$api->tidy(source => \'newer', destination => [$dir])};
    like($@, qr/Usage:.*regular/i, 'directory destination rejected');
    eval {$api->tidy(source => \'new', destination => ["$dir/missing/out"])};
    like($@, qr/(?:destination|temporary|tempfile)/i, 'write failure has output context');
    ok(!-e "$dir/missing/out", 'failed output not created');
    my $write_patch =
        patch_package('IO::Any', 'write', 'replace', sub {die 'simulated write failure'});
    eval {$api->tidy(source => \'newer', destination => ["$dir/out"])};
    like($@, qr/simulated write failure/, 'write exception propagated');
    is(IO::Any->slurp(["$dir/out"]), 'new', 'failed temporary write preserves old destination');
    my @temps = glob "$dir/.mdtidy-*";
    is_deeply(\@temps, [], 'failed temporary file cleaned');
};
subtest 'symlink destinations write the resolved target' => sub {
    my $api = formatter();
    my $dir = tempdir(CLEANUP => 1);
    IO::Any->spew(["$dir/out"], 'old');
    chmod 0640, "$dir/out" or die $!;
    symlink 'out', "$dir/link" or die $!;
    ok(eval {$api->tidy(source => \'linked', destination => ["$dir/link"]); 1},
        'symlink destination accepted')
        or diag $@;
    is(IO::Any->slurp(["$dir/out"]), 'linked', 'resolved target written');
    ok(-l "$dir/link", 'destination symlink kept');
    is((stat "$dir/out")[2] & 07777, 0640, 'resolved target permission bits kept');
    mkdir "$dir/sub" or die $!;
    symlink 'sub',         "$dir/dir-link"     or die $!;
    symlink 'missing/out', "$dir/missing-link" or die $!;
    eval {$api->tidy(source => \'newer', destination => ["$dir/dir-link"])};
    like($@, qr/Usage:.*destination/i, 'symlink to directory rejected');
    my $given = "$dir/sub/../missing-link";
    eval {$api->tidy(source => \'newer', destination => [$given])};
    like(
        $@,
        qr/Usage: destination symlink \Q$given\E cannot be resolved: \Q${\ do {local $! = 2; "$!"}}\E/,
        'unresolvable symlink names the given path and the reason'
    );
};
subtest 'Base failure after tentative edits preserves every destination form' => sub {
    my ($doc, $calls);
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id => 'MD001',
        on_tidy => sub {
            my ($self, %a) = @_;
            $doc = $a{document};
            for my $text ('first', 'second') {
                $doc->apply_edit(
                    Markdown::Tidy::Edit->new(
                        rule_id     => 'MD001',
                        revision    => $doc->revision,
                        start_byte  => 0,
                        end_byte    => length($doc->bytes),
                        replacement => $text,
                        reason      => 'Tentative text.'
                    )
                );
            }
            +{diagnostics => []};
        }
    );
    my $api = Markdown::Tidy->new(
        config => Markdown::Tidy::Config->new(
            noprofile => 1,
            registry  => Markdown::Tidy::Test::Rules->new(test_rules => [$rule]),
            argv      => ['--MD001=fix']
        )->resolve
    );
    my $analyze       = Markdown::Tidy::Document->can('analyze');
    my $analyze_patch = patch_package(
        'Markdown::Tidy::Document',
        'analyze',
        'replace',
        sub {
            my ($self, %a) = @_;
            die 'simulated Base failure' if $a{revision} == 2;
            $analyze->(@_);
        }
    );
    my $dir = tempdir(CLEANUP => 1);
    for my $dest ('same-scalar', 'same-file', 'existing', 'absent') {
        my $source = 'original';
        my $scalar = 'sentinel';
        IO::Any->spew(["$dir/in"],  $source);
        IO::Any->spew(["$dir/out"], 'sentinel');
        my $input = $dest eq 'same-file' ? ["$dir/in"] : \$source;
        my $output =
              $dest eq 'same-scalar' ? \$source
            : $dest eq 'same-file'   ? ["$dir/in"]
            : $dest eq 'existing'    ? ["$dir/out"]
            :                          ["$dir/absent"];
        eval {$api->tidy(source => $input, destination => $output)};
        like($@, qr/tidy.*MD001.*Base failure/s, 'fatal analysis cause with active rule');
        is($source,                      'original', 'caller source preserved');
        is(IO::Any->slurp(["$dir/in"]),  'original', 'source file preserved');
        is(IO::Any->slurp(["$dir/out"]), 'sentinel', 'existing destination preserved');
        ok(!-e "$dir/absent", 'absent destination never created');
        is($doc->revision, 0, 'revision rolled back after second edit fails');
        is_deeply($doc->edit_log, [], 'first tentative edit discarded');
    }
};
subtest 'cross-platform path handling with Path::Tiny' => sub {
    my $api = formatter();
    my $dir = tempdir(CLEANUP => 1);
    my $in  = path($dir)->child('sub', 'file.md');
    $in->parent->mkpath;
    $in->spew_utf8("hello\n");

    my $r = $api->check(source => $in);
    is($r->output, "hello\n", 'Path::Tiny source object accepted');

    my $out = path($dir)->child('sub', 'out.md');
    $api->tidy(source => $in, destination => $out);
    is($out->slurp_utf8, "hello\n", 'Path::Tiny destination object written');

    my (undef, $norm) = $api->_io_form('source', 'C:/foo/bar/../baz.md');
    is($norm, 'C:/foo/baz.md', 'drive letter preserved without prepended slash');
};
done_testing;
