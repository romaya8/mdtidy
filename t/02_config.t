use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use Path::Tiny qw(path);
use Cwd        qw(getcwd);
ok(eval {require Markdown::Tidy::Config; 1}, 'Config loads') or BAIL_OUT('Config missing');
sub config {Markdown::Tidy::Config->new(noprofile => 1, argv => [@_])->resolve}

sub fails {
    my ($re, @args) = @_;
    eval {config(@args)};
    like($@, $re, join(' ', @args));
}
subtest 'defaults, explicit options and typed values' => sub {
    my @argv = ('--md009=warn', '--MD013-line-length', '100');
    my $c    = Markdown::Tidy::Config->new(noprofile => 1, argv => \@argv)->resolve;
    is($c->resolve, $c, 'same cached object');
    is_deeply(\@argv, ['--md009=warn', '--MD013-line-length', '100'], 'caller argv untouched');
    is($c->policy_for('MD009'),                  'warn',  'explicit policy');
    is($c->policy_for('MD012'),                  'fix',   'fix default');
    is($c->policy_for('MD040'),                  'error', 'default reference exception enabled');
    is($c->policy_for('MD304'),                  'off',   'opt-in default');
    is($c->params_for('MD013')->{'line-length'}, 100,     'integer parameter');
    my $params = $c->params_for('MD013');
    $params->{'line-length'} = 1;
    is($c->params_for('MD013')->{'line-length'}, 100, 'defensive parameters');
    is(config('--MD009=warn', '--all=off', '--MD009=fix')->policy_for('MD009'),
        'fix', 'left-to-right all');
    is(config('--MD009=warn', '--all=off')->policy_for('MD009'), 'off', 'later all wins');
    is( config('--MD013-ignore-code-blocks', '--no-MD013-ignore-code-blocks')
            ->params_for('MD013')->{'ignore-code-blocks'},
        0,
        'boolean negation'
    );
    is(config('--MD013-ignore-code-blocks', 'false')->params_for('MD013')->{'ignore-code-blocks'},
        0, 'boolean separate value');
    is_deeply(
        config('--MD033-allowed-elements= B, em ')->params_for('MD033')->{'allowed-elements'},
        ['b', 'em'],
        'element canonicalization'
    );
    is_deeply(
        config('--MD306-languages=yaml,json')->params_for('MD306')->{languages},
        ['json', 'yaml'],
        'language canonical order'
    );
    is_deeply(config('--MD307-languages=')->params_for('MD307')->{languages},
        [], 'empty language set');
    is(config('--MD035-style= * * * ')->params_for('MD035')->{style},
        ' * * * ', 'thematic-break preserved');
    is(config('--MD026-punctuation=')->params_for('MD026')->{punctuation},
        '', 'empty literal string');
    is(config('--MD001-front-matter-title=none')->params_for('MD001')->{'front-matter-title'},
        'none', 'disabled pattern');
    my $warnings = config('--MD013-code-blocks=false')->warnings;
    like($warnings->[0], qr/deprecated/, 'explicit deprecated parameter warning');

    for my $arg (
        '--bogus=1',                             '--MD999=off',
        '--header-increment=off',                '--max-attempts=11',
        '--MD002-level=7',                       '--MD007-indent=0',
        '--MD013-line-length=-1',                '--MD013-line-length=1.5',
        '--MD013-line_length=80',                '--MD010-ignore-code-blocks=1',
        '--MD003-style=ATX',                     '--MD009=FIX',
        '--config-version=2',                    '--MD033-allowed-elements=b,,em',
        '--MD306-languages=json,json',           '--MD306-languages=yml',
        '--MD307-languages=yaml',                '--MD035-style=----\n',
        '--MD035-style=> ---',                   '--MD001-front-matter-title=(',
        '--MD001-front-matter-title=(?{ die })', '--MD001-front-matter-title=(??{ q(x) })',
        '--MD001-front-matter-title=(*{ die })', '--inplace',
        'file.md'
    ) {
        fails(qr/Unknown|Invalid|Unsupported|configuration|pattern/, $arg);
    }
};
subtest 'profile parsing, precedence and environment isolation' => sub {
    my $tmp = tempdir(CLEANUP => 1);

    sub write_profile {
        my ($path, $text) = @_;
        open my $fh, '>:raw', $path or die $!;
        print $fh $text;
        close $fh;
    }
    write_profile("$tmp/team",
        "# data only\n--all=off\n--MD026-punctuation='!#' --MD009=warn # comment\n--MD013-line-length 99\n"
    );
    my $p = Markdown::Tidy::Config->new(profile => "$tmp/team", argv => ['--MD009=fix'])->resolve;
    is($p->policy_for('MD009'),                'fix', 'explicit overrides profile');
    is($p->policy_for('MD010'),                'off', 'profile overrides defaults');
    is($p->params_for('MD026')->{punctuation}, '!#',  'quoted comment preserved');
    write_profile("$tmp/team", '--bogus');
    is($p->resolve, $p, 'profile not reread');
    write_profile("$tmp/path_obj", "--all=off\n--MD010=off\n");
    my $p_obj = Markdown::Tidy::Config->new(profile => path("$tmp/path_obj"))->resolve;
    is($p_obj->profile_path, path("$tmp/path_obj")->absolute->stringify, 'profile accepted as Path::Tiny object');

    for my $text (
        "--output=x\n",  "--profile=x\n",
        "--help\n",      "--all='off\n",
        "--all off\\\n", "--MD013-line-length\n99\n",
        "--ignore-front-matter\n", "\xff\n"
    ) {
        write_profile("$tmp/bad", $text);
        eval {Markdown::Tidy::Config->new(profile => "$tmp/bad")->resolve};
        like($@, qr/\Q$tmp\/bad\E.*(?:line|UTF-8)/s, 'profile error has source context');
    }
    eval {Markdown::Tidy::Config->new(profile => "$tmp/absent")->resolve};
    like($@, qr/profile/i, 'explicit missing profile fatal');
    eval {Markdown::Tidy::Config->new(profile => "$tmp/team", noprofile => 1)->resolve};
    like($@, qr/mutually exclusive/, 'profile conflict fatal');
    my $cwd = getcwd();
    make_path("$tmp/project/child", "$tmp/home", "$tmp/env");
    write_profile("$tmp/project/.mdtidyrc", "--MD009=off\n");
    write_profile("$tmp/home/.mdtidyrc",    "--MD009=warn\n");
    write_profile("$tmp/env/.mdtidyrc",     "--MD009=error\n");
    {
        local $ENV{HOME}   = "$tmp/home";
        local $ENV{MDTIDY} = "$tmp/env";
        chdir "$tmp/project/child" or die $!;
        is(Markdown::Tidy::Config->new->resolve->policy_for('MD009'),
            'off', 'nearest ancestor wins');
        is(config()->policy_for('MD009'), 'fix', 'no-profile ignores host environment');
        chdir "$tmp" or die $!;
        is(Markdown::Tidy::Config->new->resolve->policy_for('MD009'),
            'error', 'environment directory');
        delete $ENV{MDTIDY};
        is(Markdown::Tidy::Config->new->resolve->policy_for('MD009'), 'warn', 'home fallback');
        $ENV{MDTIDY} = "$tmp/absent";
        eval {Markdown::Tidy::Config->new->resolve};
        like($@, qr/MDTIDY/, 'defined invalid environment is fatal');
        chdir $cwd or die $!;
    }
};
subtest 'protection marker configuration' => sub {
    is(config()->as_hash->{globals}{'protect-start'}, '<!-- prettier-ignore-start -->', 'default start');
    is(config()->as_hash->{globals}{'protect-end'}, '<!-- prettier-ignore-end -->', 'default end');
    my $literal = eval {config('--protect-start=[.*]')};
    ok($literal, 'literal marker configuration accepted') or return;
    is($literal->global('protect-start'), '[.*]', 'literal marker');
    for my $name (qw(protect-start protect-end)) {
        for my $value ('', ' ', ' x', "x\t", "x\ny", "x\ry", "x\0y") {
            fails(qr/Invalid.*protect/, "--$name=$value");
        }
        fails(qr/missing value/, "--$name");
    }
    fails(qr/distinct/, '--protect-start=same', '--protect-end=same');
    my $whitespace = chr(0x2003);
    eval {config("--protect-start=$whitespace")};
    like($@, qr/Invalid.*protect/, 'Unicode whitespace-only marker rejected');
    fails(qr/Invalid.*protect/, "--protect-start=\xff");
    my $unicode = chr(0x27ea) . '.*' . chr(0x27eb);
    is(config("--protect-start=$unicode")->global('protect-start'), $unicode,
        'Unicode marker preserved literally');
    my $dir = path(tempdir(CLEANUP => 1));
    my $profile = $dir->child('markers');
    $profile->spew_utf8("--protect-start='<!-- begin -->'\n--protect-end='<!-- end -->'\n");
    my $c = Markdown::Tidy::Config->new(profile => $profile,
        argv => ['--protect-start=BEGIN'])->resolve;
    is($c->global('protect-start'), 'BEGIN', 'CLI overrides profile');
    is($c->as_hash->{globals}{'protect-end'}, '<!-- end -->', 'profile marker in dump');
};
done_testing;
