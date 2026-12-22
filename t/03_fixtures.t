use strict;
use warnings;
use Test::More;
use Test::Dirs 0.07;
use File::Find            qw(find);
use File::Temp            qw(tempdir);
use File::Copy::Recursive qw(dircopy);
use Path::Tiny            qw(path);
use JSON::PP;
use Markdown::Tidy;
use Markdown::Tidy::Config;

# An optional root lets the runner's failure reporting be tested in isolation.
my $root = path(shift(@ARGV) // 't/fixtures/rules');
my $json = JSON::PP->new->utf8->canonical->pretty;

sub snapshot {
    my ($dir) = @_;
    my %files;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                return                            if -d $_ && !-l $_;
                die "Unsupported fixture file $_" if -l $_ || !-f $_;
                $files{path($_)->relative($dir)->stringify} = path($_)->slurp_raw;
            }
        },
        "$dir"
    );
    return \%files;
}

sub source_for {
    my ($file, $bytes, $config) = @_;
    my ($id) = $file->basename =~ /^(MD\d{3})_/;
    my $skill =
           $id eq 'MD304'
        && ($config->params_for('MD304')->{schema} // '') eq 'skill'
        && $file->basename !~ /_unknown_dir/;
    if (   -d "$file.targets"
        || $id eq 'MD303'
        || $config->policy_for('MD303') ne 'off'
        || $skill) {
        my $dir = path(tempdir(CLEANUP => 1))->child('my-skill');
        $dir->mkpath;
        dircopy("$file.targets", "$dir") or die "Copy $file.targets: $!"
            if -d "$file.targets";
        my $input = $dir->child($file->basename);
        die "Target collides with input $input" if -e $input;
        $input->spew_raw($bytes);
        my $before = snapshot($dir);
        return (
            [$input->stringify],
            sub {
                is_deeply(snapshot($dir), $before, 'source and support targets preserved');
            }
        );
    }
    my $scalar = $bytes;
    return (\$scalar, sub {is($scalar, $bytes, 'scalar source preserved')});
}

sub run_case {
    my ($file) = @_;
    for my $suffix (qw(options expected)) {
        die "Missing sidecar $file.$suffix\n" unless -f "$file.$suffix";
    }
    die "Invalid fixture basename $file\n"
        unless $file->basename =~ /^MD[0-9]{3}_[A-Za-z0-9][A-Za-z0-9_-]*\.md\z/;
    my $config = Markdown::Tidy::Config->new(profile => "$file.options")->resolve;
    my ($primary) = $file->basename =~ /^(MD[0-9]{3})_/;
    die "Unknown fixture rule $primary\n" unless exists $config->registry->catalog->{$primary};
    my $input = $file->slurp_raw;
    my $call  = sub {
        my ($method, $bytes, @destination) = @_;
        my ($source, $preserved) = source_for($file, $bytes, $config);
        my ($result, $error);
        {
            local $@;
            $result = eval {
                Markdown::Tidy->new(config => $config)->$method(source => $source, @destination);
            };
            $error = $@;
        }
        $preserved->();
        die $error if length $error;
        return $result;
    };
    my $projection;
    my $output = $input;
    if (-f "$file.exception") {
        my $expected = path("$file.exception")->slurp_utf8;
        my ($operation) = $expected =~ /\Aoperation: (check|tidy)\n\n.+\n\z/s;
        die "Invalid exception framing $file.exception\n" unless $operation;
        my $dir      = path(tempdir(CLEANUP => 1));
        my $existing = $dir->child('existing.md');
        my $absent   = $dir->child('absent.md');
        $existing->spew_raw('sentinel');
        my $scalar = 'sentinel';
        my @errors;

        for my $dest ($operation eq 'check' ? (undef) : (\$scalar, ["$existing"], ["$absent"])) {
            eval {$call->($operation, $input, defined($dest) ? (destination => $dest) : ())};
            my $error = $@;
            die "Expected $operation exception was not thrown\n" unless length $error;
            $error =~ s/ at [^\n]+ line [0-9]+\.\n?\z//;
            push @errors, $error;
        }
        is_deeply(\@errors, [($errors[0]) x @errors], 'exception independent of destination');
        is($scalar,              'sentinel', 'exception preserves scalar destination');
        is($existing->slurp_raw, 'sentinel', 'exception preserves existing destination');
        ok(!-e $absent, 'exception creates no destination');
        path("$file.exception")->spew_utf8("operation: $operation\n\n$errors[0]\n");
        $projection = {
            check => $operation eq 'check'
            ? undef
            : [map {$_->as_hash} @{$call->('check', $input)->diagnostics}],
            tidy_before => undef,
            tidy_after  => undef,
            result      => undef
        };
    }
    else {
        my $check = $call->('check', $input);
        my $tidy  = $call->('tidy',  $input);
        $output     = $tidy->output;
        $projection = {
            check       => [map {$_->as_hash} @{$check->diagnostics}],
            tidy_before => [map {$_->as_hash} @{$tidy->diagnostics_before}],
            tidy_after  => [map {$_->as_hash} @{$tidy->diagnostics}],
            result      => $tidy->as_hash,
        };
        my $replayed = $input;
        for my $edit (@{$tidy->edit_log}) {
            substr($replayed, $edit->start_byte, $edit->end_byte - $edit->start_byte,
                $edit->replacement);
        }
        is($replayed, $output, 'edit history replays to actual output');
        unless ($tidy->incomplete) {
            my $repeat = $call->('tidy', $tidy->exhausted ? $input : $output);
            is($repeat->output, $output, 'repeat tidy produces identical output');
            is_deeply(
                [map {$_->as_hash} @{$repeat->diagnostics}],
                $projection->{tidy_after},
                'repeat tidy produces identical diagnostics'
            );
            if ($tidy->exhausted) {
                is_deeply($repeat->as_hash, $tidy->as_hash, 'exhausted result is deterministic');
            }
            else {ok(!$repeat->changed, 'second tidy makes no edits')}
        }
    }
    path("$file.expected")->spew_raw($output);
    path("$file.diagnostics.json")->spew_raw($json->encode($projection));
}

# TEST_FILTER=01_whitespace/ runs (and with FIXIT regenerates) one group only.
my $filter = $ENV{TEST_FILTER};
$filter =~ s{/\z}{} if defined $filter;
my @groups =
    sort grep {$_->is_dir && (!defined $filter || $_->basename eq $filter)} $root->children;
ok(@groups > 0, 'fixture groups discovered');
for my $src_dir (@groups) {
    subtest $src_dir->basename => sub {
        my $tmp_dir = temp_copy_ok("$src_dir", 'copy fixtures to temporary directory');
        my @inputs;
        find(
            {   no_chdir => 1,
                wanted   => sub {
                    if (-d $_ && /\.md\.targets\z/) {$File::Find::prune = 1; return}
                    push @inputs, path($_) if -f $_ && /\.md\z/;
                }
            },
            "$tmp_dir"
        );
        ok(@inputs > 0, 'fixture inputs discovered');
        for my $file (sort @inputs) {
            subtest $file->relative("$tmp_dir")->stringify => sub {
                my $ok    = eval {run_case($file); 1};
                my $error = $@;
                ok($ok, 'fixture executes') or diag "$file: $error";
            };
        }
        is_dir("$tmp_dir", "$src_dir", $src_dir->basename . ' fixtures as expected', [], 'verbose');
    };
}
done_testing;
