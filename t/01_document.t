use strict;
use warnings;
use Test::More;
use Monkey::Patch::Action qw(patch_package);
use Encode                qw(encode);
use Scalar::Util          qw(refaddr);
ok(eval {require Markdown::Tidy::Document; require Markdown::Tidy::Block; 1},
    'document classes load')
    or BAIL_OUT('document missing');
sub doc {Markdown::Tidy::Document->new(bytes => $_[0])}
subtest 'lossless physical lines and separators' => sub {
    for my $bytes ('', "\n", "\r\n\r\n", "\nA\r\n\rB\n\n", "  \n\t\r", "last",
        encode('UTF-8', "\x{e4}\r\n\x{1f600}")) {
        my $d = doc($bytes);
        is($d->revision,                            0,      'initial revision');
        is(join('', map {$_->bytes} @{$d->blocks}), $bytes, 'lossless block coverage');
        my $end = 0;
        for my $block (@{$d->blocks}) {
            is($block->start_byte, $end, 'contiguous spans');
            $end = $block->end_byte;
            is(join('', @{$block->lines}), $block->bytes, 'raw lines roundtrip');
            my $lines = $block->lines;
            push @$lines, 'fake';
            isnt(join('', @$lines), join('', @{$block->lines}), 'defensive lines');
        }
        is($end, length($bytes), 'complete coverage');
    }
    my $d = doc("\n\ntext\n\n\n");
    is_deeply(
        [map {$_->is_separator ? 1 : 0} @{$d->blocks}],
        [1, 1, 0, 1, 1],
        'one-empty-line separators'
    );
    is_deeply([map {$_->first_line} @{$d->blocks}], [1, 2, 3, 4, 5], 'physical lines preserved');
    my $views = $d->blocks;
    pop @$views;
    is(scalar @{$d->blocks}, 5, 'defensive block array');
};
subtest 'fences, containers and defensive metadata' => sub {
    my $fenced = doc("before\n```json\r\n{}\r\n\r\n```\r\nafter\n");
    is(scalar @{$fenced->blocks}, 3, 'split and merge around fence boundaries');
    is_deeply(
        $fenced->blocks->[1]->lines,
        ["```json\r\n", "{}\r\n", "\r\n", "```\r\n"],
        'fence absorbs empty lines'
    );
    my $f = $fenced->fences->[0];
    is_deeply($f->{opener_span},  [7,  16], 'opener exact byte range');
    is_deeply($f->{content_span}, [16, 22], 'raw content span');
    is_deeply($f->{closer_span},  [22, 27], 'closer span');
    is($f->{revision}, 0, 'bound revision');
    $f->{content_span}[0] = 99;
    is($fenced->fences->[0]{content_span}[0],  16, 'nested metadata defensive');
    is(scalar @{$fenced->blocks->[1]->fences}, 1,  'block metadata');

    for my $case (
        ["````\n```\n~~~\n#####\n\n", 1, undef],
        ["~~~\nx\n~~~~  \t\n",        1, 6],
        ["    ```\n",                 0, undef],
        ["```bad`info\n",             0, undef],
        ["~~~info`allowed\n",         1, undef],
        ["```\nx\n``` trailing\n",    1, undef],
    ) {
        my $d = doc($case->[0]);
        is(scalar @{$d->fences}, $case->[1], 'opening conditions');
        if ($case->[1]) {
            is($d->fences->[0]{closer_span} ? $d->fences->[0]{closer_span}[0] : undef,
                $case->[2], 'closing conditions');
        }
    }
    for my $case (
        ["```\nx",                                       5,  '',     1, "\n"],
        ["> ```\r\n> x\r\nout\r\n",                      12, '> ',   0, "\r\n"],
        ["- ```\n  x\n- next\n",                         10, '  ',   0, "\n"],
        ["> - ```\n>   x\n> out\n",                      14, '>   ', 0, "\n"],
        ["- item\n\n  ```\n  x\nout\n",                  18, '  ',   0, "\n"],
        ["- item\nlazy text\n  ```\n  x\n- next\n",      27, '  ',   0, "\n"],
        ["> item\nlazy text\n> ```\n> x\nout\n",         27, '> ',   0, "\n"],
        ["- outer\n  - inner\n    ```\n    x\n  next\n", 32, '    ', 0, "\n"],
    ) {
        my $f = doc($case->[0])->fences->[0];
        ok($f, 'container fence recognized') or next;
        is($f->{implicit_end_byte},               $case->[1], 'container or EOF termination');
        is($f->{closing_insertion}{prefix_bytes}, $case->[2], 'insertion container prefix');
        is($f->{closing_insertion}{needs_leading_terminator}, $case->[3], 'missing EOL context');
        is($f->{closing_insertion}{terminator_bytes},         $case->[4], 'preceding EOL');
    }
    my $hr = doc("* * *\n  ```\nx\n")->fences->[0];
    is_deeply($hr->{container_context}, [], 'thematic break is not a list');
    is_deeply(
        doc("> item\nlazy text\n> ```\n> x\nout\n")
            ->fences->[0]{container_context}[0]{opening_span},
        [0, 7],
        'lazy paragraph retains original quote context'
    );
    for my $source ("-\t```\n\tx\nnext\n", ">\t```\n>\tx\nnext\n") {
        my $f = doc($source)->fences->[0];
        ok($f && @{$f->{container_context}}, 'tab-indented container recognized');
        is($f->{implicit_end_byte}, index($source, 'next'),
            'tabbed container terminates correctly');
    }
};
subtest 'snapshot ownership and constructor validation' => sub {
    my $copy     = 'original';
    my $snapshot = doc($copy);
    $copy = 'other';
    is($snapshot->bytes, 'original', 'own source snapshot');
    is( Markdown::Tidy::Document->new(bytes => 'actual', original_bytes => 'forged')
            ->original_bytes,
        'actual',
        'original bytes are derived from supplied source'
    );
    my $derived = Markdown::Tidy::Block->new(
        source_bytes => "real\n",
        revision     => 0,
        start_byte   => 0,
        end_byte     => 5,
        first_line   => 1,
        bytes        => 'forged',
        _lines       => ['forged']
    );
    is($derived->bytes, "real\n", 'derived block bytes cannot be injected');
    is_deeply($derived->lines, ["real\n"], 'derived raw lines cannot be injected');

    for my $args (
        {source_bytes => 'abc',  revision => 0, start_byte => 2, end_byte => 1, first_line => 1},
        {source_bytes => "ab\n", revision => 0, start_byte => 1, end_byte => 3, first_line => 1},
        {source_bytes => 'abc',  revision => 0, start_byte => 0, end_byte => 3, first_line => 2},
    ) {
        eval {Markdown::Tidy::Block->new(%$args)};
        like($@, qr/span|line|boundary/, 'invalid block rejected');
    }
    my %span = (revision => 0, start_byte => 0, end_byte => 3, first_line => 1);
    for my $source ([], [source_bytes => undef], [source_bytes => ["ab\n"]],
        [source_bytes => "ab\n", _source => \"ab\n"]) {
        eval {Markdown::Tidy::Block->new(%span, @$source)};
        like($@, qr/\A[^\n]*source_bytes/, 'invalid source_bytes argument named in the error');
    }
};
subtest 'blocks share one source snapshot' => sub {
    my $blocks  = doc("# T\n\nText.\n")->blocks;
    my %sources = map {refaddr($_->_source) => 1} @$blocks;
    is(scalar keys %sources, 1, 'all blocks reference one source scalar');
};
subtest 'CommonMark list opening restrictions' => sub {
    for my $marker ('-', '- ', '-    ', '1.', '2.  ') {
        my $indent = $marker =~ /^[0-9]/ ? 3 : 2;
        my $prefix = ' ' x $indent;
        my $source = "$marker\n${prefix}```\n${prefix}x\nnext\n";
        my $f      = doc($source)->fences->[0];
        is( $f->{implicit_end_byte},
            index($source, 'next'),
            'empty marker item ends before dedented text'
        );
        is($f->{closing_insertion}{prefix_bytes},
            $prefix, 'empty marker uses marker width plus one');
    }
    is_deeply(doc("foo\n2. ```\nbar\n")->fences, [],
        'ordered start two cannot interrupt paragraph');
    my $empty = doc("foo\n*\n  ```\nbar\n")->fences->[0];
    is_deeply($empty->{container_context}, [], 'empty bullet cannot interrupt paragraph');
    ok(@{doc("foo\n1. ```\n   x\nnext\n")->fences}, 'ordered start one can interrupt');
    ok(@{doc("foo\n- ```\n  x\nnext\n")->fences},   'nonempty bullet can interrupt');
};
subtest 'empty list items end on the next blank line' => sub {
    for my $case (
        ["-\n\n  ```\n  x\nout\n",                [],                       '',   1],
        ["1.\n \t\n   ```\n   x\nout\n",          [],                       '',   1],
        ["- outer\n  -\n\n    ```\n    x\nout\n", [['list', [0, 8]]],       '  ', 0],
        ["> -\n>\n>   ```\n>   x\n> out\n",       [['blockquote', [0, 4]]], '> ', 1],
        [   "- > -\n  >\n  >   ```\n  >   x\nout\n",
            [['list', [0, 6]], ['blockquote', [0, 6]]],
            '  > ', 0
        ],
        ["-\n  -\n\n    ```\n    x\nout\n",  [['list', [0, 2]]], '  ', 0],
        ["-\n  text\n\n  ```\n\n  x\nout\n", [['list', [0, 2]]], '  ', 0],
        ["-\n  ```\n\n  x\nout\n",           [['list', [0, 2]]], '  ', 0],
    ) {
        my ($source, $context, $prefix, $eof) = @$case;
        my $d = doc($source);
        is(scalar @{$d->fences}, 1, 'one fence after empty-item lifecycle');
        my $f       = $d->fences->[0];
        my $start   = rindex($source, "\n", index($source, '```')) + 1;
        my $content = index($source, "\n", $start) + 1;
        my $end     = $eof ? length($source) : rindex($source, 'out');
        is_deeply($f->{opener_span},  [$start,   $content], 'exact opener span');
        is_deeply($f->{content_span}, [$content, $end],     'exact content span');
        is($f->{implicit_end_byte}, $end, 'empty-item lifecycle determines boundary');
        is_deeply([map {[$_->{kind}, $_->{opening_span}]} @{$f->{container_context}}],
            $context, 'only surviving containers own the fence');
        is_deeply(
            $f->{closing_insertion},
            {   byte_offset              => $end,
                prefix_bytes             => $prefix,
                terminator_bytes         => "\n",
                needs_leading_terminator => 0,
            },
            'closing insertion uses surviving container context'
        );
        is(join('', map {$_->bytes} @{$d->blocks}), $source, 'lifecycle preserves source bytes');
    }
};
subtest 'snapshot validation work is shared across blocks' => sub {
    my ($validated_bytes, $split_bytes) = (0, 0);
    my $valid       = Markdown::Tidy::Util::Bytes->can('valid_bytes');
    my $lines       = Markdown::Tidy::Util::Bytes->can('lines');
    my $valid_patch = patch_package('Markdown::Tidy::Util::Bytes', 'valid_bytes', 'replace',
        sub {$validated_bytes += length($_[0]); $valid->(@_)});
    my $lines_patch = patch_package('Markdown::Tidy::Util::Bytes', 'lines', 'replace',
        sub {$split_bytes += length($_[0]); $lines->(@_)});
    my $bytes = "\n" x 1000;
    my $d     = doc($bytes);
    is(scalar @{$d->blocks},                    1000,   'each empty line remains its own block');
    is(join('', map {$_->bytes} @{$d->blocks}), $bytes, 'shared facts preserve exact coverage');
    cmp_ok(
        $validated_bytes, '<=',
        length($bytes) * 4,
        'UTF-8 validation work grows with snapshot size'
    );
    cmp_ok($split_bytes, '<=', length($bytes) * 4, 'line splitting work grows with snapshot size');
};
subtest 'sibling list items and rejected paragraph markers' => sub {
    for my $source (
        "1. foo\n2. ```\n   x\nout\n",
        "- foo\n-\n  ```\n  x\nout\n",
        "> 1. foo\n> 2. ```\n>    x\n> out\n",
    ) {
        my $f = doc($source)->fences->[0];
        ok($f, 'fence in sibling item recognized') or next;
        my $boundary = index($source, $source =~ /^>/ ? '> out' : 'out');
        is($f->{implicit_end_byte}, $boundary, 'sibling item fence ends before dedented text');
        ok(@{$f->{container_context}}, 'list context retained');
    }
    is_deeply(doc("foo\n2. bar\n2. ```\n   x\nout\n")->fences,
        [], 'rejected ordered marker retains paragraph state for following lines');
    is_deeply(doc("foo\n```bad`info\n2. ```\n   x\nout\n")->fences,
        [], 'invalid backtick opener remains paragraph text');
    my $quoted = doc("> foo\n2. bar\n> ```\n> x\nout\n")->fences->[0];
    is_deeply($quoted->{container_context}[0]{opening_span},
        [0, 6], 'noninterrupting ordered text can continue a quoted paragraph lazily');
};
subtest 'ordinary text and contextual Setext underlines' => sub {
    for my $text ('=', '==', '--', '=-', '<nothtml') {
        is_deeply(doc("$text\n2. ```\nbar\n")->fences,
            [], "$text starts ordinary paragraph text rather than allowing ordered interruption");
    }
    for my $underline ('=', '==', '--') {
        my $source = "title\n$underline\n2. ```\n   x\nout\n";
        my $f      = doc($source)->fences->[0];
        ok($f, 'Setext underline ends a preceding paragraph') or next;
        is( $f->{implicit_end_byte},
            index($source, 'out'),
            'following ordered item retains its boundary'
        );
    }
    my $f = doc("> text\n<nothtml\n> ```\n> x\nout\n")->fences->[0];
    is_deeply($f->{container_context}[0]{opening_span},
        [0, 7], 'unknown HTML-like text retains lazy quote paragraph context');
};
subtest 'fence overlap queries' => sub {
    my $md = encode('UTF-8', <<'MARKDOWN');
Line 1 (not fenced)
```
Line 3 (fenced)
Line 4 (fenced)
```
Line 6 (not fenced)
MARKDOWN
    my $doc = Markdown::Tidy::Document->new(bytes => $md);

    ok(!$doc->is_fenced_line(1), 'line 1 not fenced');
    ok($doc->is_fenced_line(2), 'line 2 (opener) fenced');
    ok($doc->is_fenced_line(3), 'line 3 fenced');
    ok($doc->is_fenced_line(4), 'line 4 fenced');
    ok($doc->is_fenced_line(5), 'line 5 (closer) fenced');
    ok(!$doc->is_fenced_line(6), 'line 6 not fenced');

    my $offset_line3 = index($doc->bytes, "Line 3");
    ok($doc->is_fenced_byte($offset_line3), 'offset in line 3 is fenced');
    my $offset_line1 = index($doc->bytes, "Line 1");
    ok(!$doc->is_fenced_byte($offset_line1), 'offset in line 1 not fenced');
};
done_testing;
