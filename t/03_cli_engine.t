use strict;
use warnings;
use Test::More;
use Monkey::Patch::Action qw(patch_package);
use IO::String;
use IO::Any;
use File::Temp ();
use lib 't/lib';
use Markdown::Tidy::CLI;
use Markdown::Tidy::Test::Rules;
use Markdown::Tidy::Edit;

sub run_cli {
    my ($rule, $input, @options) = @_;
    my $registry = Markdown::Tidy::Test::Rules->new(test_rules => [$rule]);
    my ($stdout, $stderr) = ('', '');
    open my $out, '>:raw', \$stdout or die $!;
    open my $err, '>:raw', \$stderr or die $!;
    open my $in,  '<:raw', \$input  or die $!;
    my $registry_patch = patch_package('Markdown::Tidy::Rules', 'new', 'replace', sub {$registry});
    my $status         = Markdown::Tidy::CLI->run(
        argv   => ['--noprofile', '--all=off', @options],
        stdin  => $in,
        stdout => $out,
        stderr => $err
    );
    return ($status, $stdout, $stderr);
}

sub diagnostic {
    +{  rule       => 'MD001',
        line       => 1,
        column     => 1,
        policy     => 'fix',
        message    => 'Violation remains.',
        correction => {status => 'unavailable', message => 'The intended value is unknown.'}
    };
}
subtest 'check/report policy matrix and unavailable corrections' => sub {
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {
            my $d = diagnostic();
            $d->{correction} = {status => 'not-requested', message => undef};
            [$d];
        },
        on_tidy => sub {+{diagnostics => [diagnostic()]}}
    );
    for my $policy (qw(off warn error fix)) {
        my ($status, $out, $err) = run_cli($rule, 'original', "--MD001=$policy");
        is($status, $policy eq 'error' || $policy eq 'fix' ? 1 : 0, 'check status follows policy');
        is($out,    '', 'check has no formatted stdout');
        if ($policy eq 'fix') {
            like(
                $err,
                qr/Automated fix is not possible: The intended value is unknown/,
                'report-only explains unavailable correction'
            );
        }
        else {unlike($err, qr/Automated fix/, 'non-fix policy requests no assessment')}
    }
    my ($status, $out, $err) = run_cli($rule, 'original', '--MD001=fix', '--output=-');
    is($status, 1,          'unavailable fix is normal invalid completion');
    is($out,    'original', 'unavailable fix retains source');
    like($err, qr/Violation remains/, 'original violation explained');
    like(
        $err,
        qr/Automated fix is not possible: The intended value is unknown/,
        'unavailable reason'
    );
    unlike($err, qr/exhausted ten/, 'unchanged input does not exhaust');
};
subtest 'fatal edit processing publishes no tentative output or report' => sub {
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id => 'MD001',
        on_tidy => sub {
            my ($self, %a) = @_;
            my $doc = $a{document};
            $doc->apply_edit(
                Markdown::Tidy::Edit->new(
                    rule_id     => 'MD001',
                    revision    => 0,
                    start_byte  => 0,
                    end_byte    => length($doc->bytes),
                    replacement => 'tentative',
                    reason      => 'Tentative reason.'
                )
            );
            die 'fatal rule failure';
        }
    );
    my ($status, $out, $err) = run_cli($rule, 'original', '--MD001=fix', '--output=-');
    is($status, 3,  'genuine failures retain status three');
    is($out,    '', 'no tentative stdout');
    like($err, qr/fatal rule failure/, 'cause reported');
    unlike($err, qr/Tentative reason|--- original/, 'no rolled-back changes published');
};
subtest 'stdout failures and raw output bytes' => sub {
    my $registry       = Markdown::Tidy::Test::Rules->new;
    my $registry_patch = patch_package('Markdown::Tidy::Rules', 'new', 'replace', sub {$registry});
    my $stderr         = '';
    open my $err, '>:raw', \$stderr or die $!;
    my $input = 'valid';
    open my $in,   '<:raw', \$input     or die $!;
    open my $full, '>',     '/dev/full' or die $!;
    my $status = Markdown::Tidy::CLI->run(
        argv   => ['--noprofile', '--all=off', '--output=-'],
        stdin  => $in,
        stdout => $full,
        stderr => $err
    );
    is($status, 3, 'stdout write/flush failure operational');
    like($stderr, qr/Cannot (?:write|flush)/, 'stdout error explains operation');
    close $full;
    my $stdout = '';
    open my $encoded, '>:encoding(UTF-8)', \$stdout or die $!;
    my $bytes = "\xc3\xa4";
    open my $unicode_in, '<:raw', \$bytes or die $!;
    $status = Markdown::Tidy::CLI->run(
        argv   => ['--noprofile', '--all=off', '--output=-'],
        stdin  => $unicode_in,
        stdout => $encoded,
        stderr => $err
    );
    is($status, 0, 'raw output success');
    close $encoded;
    is($stdout, "\xc3\xa4", 'inherited output encoding cannot alter source bytes');
};
subtest 'EOF boundary reporting distinguishes decoded findings from invalid bytes' => sub {
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id  => 'MD001',
        on_check => sub {
            +[
                {   rule        => 'MD001',
                    line        => undef,
                    column      => undef,
                    byte_offset => 3,
                    policy      => 'error',
                    message     => 'EOF finding.',
                    correction  => {status => 'not-requested', message => undef}
                }
            ];
        }
    );
    my ($status, $out, $err) = run_cli($rule, 'abc', '--MD001=error');
    is($status, 1, 'ordinary EOF finding remains a normal violation');
    like($err, qr/EOF.*byte 3.*MD001/, 'EOF label with boundary offset');
};
subtest 'inplace writes the file it read even if the symlink is swapped meanwhile' => sub {
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    IO::Any->spew(["$dir/$_"], $_) for qw(read other);
    symlink 'read', "$dir/link" or die $!;
    my $rule = Markdown::Tidy::Test::Rule->new(
        rule_id => 'MD001',
        on_tidy => sub {
            my ($self, %a) = @_;
            my $doc = $a{document};
            return +{diagnostics => []} if $doc->revision;
            unlink "$dir/link" or die $!;
            symlink 'other', "$dir/link" or die $!;
            $doc->apply_edit(
                Markdown::Tidy::Edit->new(
                    rule_id     => 'MD001',
                    revision    => 0,
                    start_byte  => 0,
                    end_byte    => length($doc->bytes),
                    replacement => 'tidied',
                    reason      => 'Tidied.'
                )
            );
            return +{diagnostics => []};
        }
    );
    my ($status, $out, $err) = run_cli($rule, '', '--MD001=fix', '--inplace', "$dir/link");
    is($status, 0, 'inplace through swapped symlink succeeds') or diag $err;
    is(IO::Any->slurp(["$dir/read"]),  'tidied', 'file that was read receives the output');
    is(IO::Any->slurp(["$dir/other"]), 'other',  'new symlink target untouched');
};
done_testing;
