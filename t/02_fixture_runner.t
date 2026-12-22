use strict;
use warnings;
use Test::More;
use Capture::Tiny qw(capture);
use File::Temp    qw(tempdir);
use Path::Tiny    qw(path);
use JSON::PP;

# Spawned runners must see every group unless a subtest sets a filter.
delete $ENV{TEST_FILTER};

my $root  = path(tempdir(CLEANUP => 1));
my $group = $root->child('01_failures');
$group->mkpath;
my $template = path('t/fixtures/rules/01_whitespace/MD047_trailing_newline.md');
for my $name (qw(output diagnostics missing later)) {
    for my $suffix ('', '.options', '.expected', '.diagnostics.json') {
        next if $name eq 'missing' && $suffix eq '.expected';
        path("$template$suffix")->copy($group->child("MD047_$name.md$suffix"));
    }
}
$group->child('MD047_output.md.expected')->spew_raw("wrong output\n");
$group->child('MD047_diagnostics.md.diagnostics.json')->spew_raw("{}\n");
my $later = $root->child('02_later');
$later->mkpath;
for my $suffix ('', '.options', '.expected', '.diagnostics.json') {
    path("$template$suffix")->copy($later->child("MD047_ok.md$suffix"));
}
my ($stdout, $stderr, $status) = capture {
    local $ENV{FIXIT} = 0;
    system $^X, '-Ilib', 't/03_fixtures.t', "$root";
    $?;
};
ok($status != 0, 'fixture mismatches fail the runner');
like(
    $stderr,
    qr/MD047_output\.md\.expected.*?wrong output/s,
    'output mismatch names the file and shows a diff'
);
like(
    $stderr,
    qr/MD047_diagnostics\.md\.diagnostics\.json.*?@@/s,
    'diagnostic mismatch names the file and shows a diff'
);
like(
    $stderr,
    qr/MD047_missing\.md.*?Missing sidecar/s,
    'missing expectation reports the case and cause'
);
like(
    $stdout,
    qr/ok \d+ - 02_later fixtures as expected/,
    'independent groups still execute after failures'
);
is( $group->child('MD047_output.md.expected')->slurp_raw,
    "wrong output\n",
    'normal comparison leaves checked-in expectations unchanged'
);

subtest 'TEST_FILTER runs only the named fixture group' => sub {
    for my $filter ('02_later/', '02_later') {
        my ($out, $err, $exit) = capture {
            local $ENV{FIXIT}       = 0;
            local $ENV{TEST_FILTER} = $filter;
            system $^X, '-Ilib', 't/03_fixtures.t', "$root";
            $?;
        };
        # Exit 0 implies 02_later ran: 01_failures fails, and so does an empty selection.
        is($exit, 0, "filter '$filter' runs only 02_later") or diag $out, $err;
    }
    my ($out, $err, $exit) = capture {
        local $ENV{FIXIT}       = 0;
        local $ENV{TEST_FILTER} = 'no_such_group/';
        system $^X, '-Ilib', 't/03_fixtures.t', "$root";
        $?;
    };
    ok($exit != 0, 'a filter matching no group fails');
};

subtest 'FIXIT regenerates checked-in expectations from actual results' => sub {
    my $update_root = path(tempdir(CLEANUP => 1));
    my $dir         = $update_root->child('01_update');
    $dir->mkpath;
    my $file = $dir->child('MD047_update.md');
    for my $suffix ('', '.options', '.expected') {
        path("$template$suffix")->copy("$file$suffix");
    }
    my ($out, $err, $exit) = capture {
        local $ENV{FIXIT} = 0;
        system $^X, '-Ilib', 't/03_fixtures.t', "$update_root";
        $?;
    };
    ok($exit != 0, 'normal run fails on unrecorded results');
    like(
        $out,
        qr/^\s*ok \d+ - fixture executes$/m,
        'new case executes without a diagnostics sidecar'
    );
    ok(!-e "$file.diagnostics.json", 'normal run leaves missing source diagnostics absent');
    path("$file.expected")->spew_raw("outdated output\n");
    ($out, $err, $exit) = capture {
        local $ENV{FIXIT} = 1;
        system $^X, '-Ilib', 't/03_fixtures.t', "$update_root";
        $?;
    };
    is($exit, 0, 'FIXIT run succeeds') or diag $out, $err;
    for my $suffix ('.expected', '.diagnostics.json', '', '.options') {
        is( -f "$file$suffix" ? path("$file$suffix")->slurp_raw : undef,
            path("$template$suffix")->slurp_raw,
            length($suffix) && $suffix ne '.options'
            ? "FIXIT writes $suffix from actual results"
            : "FIXIT preserves input$suffix"
        );
    }
    ($out, $err, $exit) = capture {
        local $ENV{FIXIT} = 0;
        system $^X, '-Ilib', 't/03_fixtures.t', "$update_root";
        $?;
    };
    is($exit, 0, 'normal comparison passes after regeneration') or diag $out, $err;
};

subtest 'expected exceptions are captured and compared' => sub {
    my $hook_dir = path(tempdir(CLEANUP => 1));
    $hook_dir->child('FixtureFailure.pm')->spew_raw(<<'HOOK');
package FixtureFailure;
use Markdown::Tidy;
use Monkey::Patch::Action qw(patch_package);
our $patch;
sub import {
    my ($class, $operation) = @_;
    $patch = patch_package('Markdown::Tidy', $operation, 'replace', sub {die 'fixture failure.'});
}
1;
HOOK
    for my $operation (qw(check tidy)) {
        my $exception_root = path(tempdir(CLEANUP => 1));
        my $dir            = $exception_root->child('01_exception');
        $dir->mkpath;
        my $file = $dir->child('MD047_exception.md');
        $file->spew_raw($template->slurp_raw);
        path("$file.expected")->spew_raw($template->slurp_raw);
        path("$template.options")->copy("$file.options");
        path("$file.exception")->spew_raw("operation: $operation\n\nfixture failure.\n");
        my $j    = JSON::PP->new->utf8->canonical->pretty;
        my $gold = $j->decode(path("$template.diagnostics.json")->slurp_raw);
        $gold->{$_} = undef for qw(tidy_before tidy_after result);
        $gold->{check} = undef if $operation eq 'check';
        path("$file.diagnostics.json")->spew_raw($j->encode($gold));
        my ($out, $err, $exit) = capture {
            local $ENV{FIXIT} = 0;
            system $^X, '-Ilib', "-I$hook_dir", "-MFixtureFailure=$operation",
                't/03_fixtures.t', "$exception_root";
            $?;
        };
        is($exit, 0, "$operation exception projection and destination preservation pass")
            or diag $out, $err;
    }
};
done_testing;
