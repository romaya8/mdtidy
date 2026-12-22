package Markdown::Tidy::CLI;
use strict;
use warnings;
use Carp   qw(croak);
use Cwd ();
use Encode qw(encode);
use Errno  qw(ENOENT);
use JSON::PP;
use Pod::Usage;
use Markdown::Tidy;
use Getopt::Long;

sub run {
    my ($class, %args) = @_;
    my @argv = @{$args{argv} // []};
    my $in   = $args{stdin}  // \*STDIN;
    my $out  = $args{stdout} // \*STDOUT;
    my $err  = $args{stderr} // \*STDERR;
    local $SIG{PIPE} = 'IGNORE';
    my $status = 0;
    my $stage  = 'operational';
    my $ok     = eval {
        binmode($out, ':raw') or croak "Cannot write raw stdout: $!";
        binmode($err, ':raw') or croak "Cannot write raw stderr: $!";
        my $registry = Markdown::Tidy::Rules->new;
        $registry->catalog;
        $stage = 'usage';
        my ($options, $inputs, $modes) = _parse(\@argv, $registry);
        if ($modes->{help}) {
            pod2usage(
                -input    => $args{pod_file} // $0,
                -output   => $out,
                -exitval  => 'NOEXIT',
                -verbose  => 99,
                -sections => 'NAME|SYNOPSIS|DESCRIPTION'
            );
        }
        elsif ($modes->{version}) {
            _print($out, Markdown::Tidy->version . "\n");
        }
        else {
            my @options    = @$options;
            my @inputs     = @$inputs;
            my %modes      = %$modes;
            my $inspection = grep {$modes{$_}} qw(dump-profile dump-config list-rules);
            croak
                'Usage: inspection options cannot be combined with document inputs or output modes'
                if $inspection && (@inputs || $modes{inplace} || exists($modes{output}));
            croak 'Usage: --inplace and --output are mutually exclusive'
                if $modes{inplace} && exists($modes{output});
            @inputs = ('-') unless @inputs;
            croak 'Usage: stdin must be the only input' if @inputs > 1 && grep {$_ eq '-'} @inputs;
            croak 'Usage: --output requires exactly one input'
                if exists($modes{output}) && @inputs != 1;

            my %missing_inplace;
            if ($modes{inplace}) {
                for my $input (@inputs) {
                    my $kind = $input ne '-' && length($input) && $input !~ /\0/
                        ? _file_kind($input)
                        : 'other';
                    croak 'Usage: --inplace requires named regular files or symlinks to them, never stdin'
                        if $kind eq 'other';
                    $missing_inplace{$input} = 1 if $kind eq 'missing';
                }
            }
            my $config =
                Markdown::Tidy::Config->new(registry => $registry, argv => \@options)->resolve;
            my $api = Markdown::Tidy->new(config => $config);
            if ($modes{'dump-config'}) {
                _print($out, JSON::PP->new->canonical->pretty->utf8->encode($config->as_hash));
            }
            elsif ($modes{'dump-profile'}) {
                my $path = $config->profile_path;
                _print($out,
                    defined($path)
                    ? encode('UTF-8', "$path\n" . $config->profile_content)
                    : "No profile selected.\n");
            }
            elsif ($modes{'list-rules'}) {
                _print(
                    $out,
                    encode(
                        'UTF-8',
                        join(
                            '',
                            map {
                                      $_->id . ' '
                                    . $config->policy_for($_->id) . ' '
                                    . join(',', @{$_->aliases}) . ' '
                                    . $_->description . "\n"
                            } @{$registry->ordered}
                        )
                    )
                );
            }
            else {
                $stage = 'operational';
                $api->_require_ready;
                $api->_io_form('destination', [$modes{output}])
                    if exists($modes{output}) && $modes{output} ne '-';
                $stage = 'operational';
                for my $input (@inputs) {
                    my $source;
                    if ($input eq '-') {
                        binmode($in, ':raw') or croak "Cannot read raw stdin: $!";
                        my $bytes = '';
                        while (1) {
                            my $n = read($in, my $part, 65536);
                            croak "Cannot read stdin: $!" unless defined $n;
                            last                          unless $n;
                            $bytes .= $part;
                        }
                        $source = \$bytes;
                    }
                    else {$source = [$input]}
                    my $processed = eval {
                        my $missing = $missing_inplace{$input};
                        if (!$missing && $input ne '-') {
                            my (undef, $path) = $api->_io_form('source', $source);
                            $missing = _file_kind($path) eq 'missing';
                        }
                        if ($missing) {
                            my $display = $input;
                            $display =~ s/\r/\\r/g;
                            $display =~ s/\n/\\n/g;
                            utf8::encode($display) if utf8::is_utf8($display);
                            local $! = ENOENT;
                            _print($err, "$display: $!\n");
                            $status = 3;
                        }
                        else {
                            my $target =
                                $modes{inplace} && -l $input ? Cwd::realpath($input) : $input;
                            my $tidy = $modes{inplace} || exists($modes{output});
                            my $result =
                                $tidy ? $api->tidy(source => $source) : $api->check(source => $source);
                            unless ($result->incomplete) {
                                if ($modes{inplace} && $result->changed) {
                                    $api->_write([$target], $result->output);
                                }
                                elsif (exists($modes{output})) {
                                    $modes{output} eq '-'
                                        ? _print($out, $result->output)
                                        : $api->_write([$modes{output}], $result->output);
                                }
                            }
                            my $reasons = $tidy ? {} : $api->_assessment($result, $source);
                            _report($err, $input, $result, $modes{verbose}, $reasons, $api);
                            $status = 3 if $result->incomplete;
                            $status = 1 if !$result->is_valid && $status < 1;
                        }
                        1;
                    };
                    unless ($processed) {
                        my $error = $@;
                        _print($err,
                            encode('UTF-8', "$input: no document location available: $error"));
                        my $err_status = $error =~ /\AUsage:/ ? 2 : 3;
                        $status = $err_status if $err_status > $status;
                    }
                }
            }
        }
        1;
    };
    unless ($ok) {
        my $error = $@;
        eval {_print($err, encode('UTF-8', $error))};
        return $stage eq 'usage' || $error =~ /\AUsage:/ ? 2 : 3;
    }
    return $status;
}

sub _parse {
    my ($argv, $registry) = @_;
    my $config = Markdown::Tidy::Config->new(registry => $registry, noprofile => 1);
    my %names  = map {$_ => 1} qw(profile noprofile all config-version protect-start protect-end);
    for my $rule (values %{$registry->catalog}) {
        my $id = lc $rule->id;
        $names{$id} = 1;
        $names{"$id-$_"} = 1 for keys %{$rule->parameter_schema};
    }
    my @normalized;
    for (my $i = 0; $i < @$argv; ++$i) {
        my $arg = $argv->[$i];
        if ($arg eq '--') {push @normalized, @$argv[$i .. $#$argv]; last}
        croak "Usage: unknown option $arg" if $arg =~ /\A-[^-]/ && $arg ne '-h' && $arg ne '-v';
        croak "Usage: unknown option $arg" if lc($arg) eq '--h';
        if ($arg =~ /\A--([^=]+)(?:=(.*))?\z/s) {
            my ($name, $value) = (lc($1), $2);
            my $base    = $name;
            my $negated = $base =~ s/\Ano-//;
            if ($config->_is_boolean_option($base)) {
                croak "Usage: invalid negated option $arg" if $negated && defined($value);
                if (   !defined($value)
                    && !$negated
                    && $i + 1 < @$argv
                    && $argv->[$i + 1] =~ /\A(?:true|false)\z/) {
                    $value = $argv->[++$i];
                }
                $value //= $negated ? 'false' : 'true';
                push @normalized, "--$base=$value";
                next;
            }
            push @normalized, $arg;
            if (!defined($value) && ($names{$name} || $name eq 'output') && $i + 1 < @$argv) {
                push @normalized, $argv->[++$i];
            }
        }
        else {push @normalized, $arg}
    }
    my (@options, %modes, @specification);
    for my $name (sort keys %names) {
        push @specification, "$name=s" => sub {push @options, "--$name=$_[1]"};
    }
    for my $name (qw(inplace dump-profile dump-config list-rules)) {
        push @specification, $name => sub {$modes{$name} = 1};
    }
    push @specification,
        'verbose|v' => sub {$modes{verbose} = 1},
        'help|h'    => sub {$modes{help}    = 1},
        'version'   => sub {$modes{version} = 1},
        'output=s'  => sub {
        croak 'Usage: duplicate --output' if exists $modes{output};
        croak 'Usage: --output needs a filename' unless length($_[1]);
        $modes{output} = $_[1];
        };
    my $parser = Getopt::Long::Parser->new(
        config => [qw(no_auto_abbrev ignore_case no_getopt_compat permute)]);
    my @warnings;
    local $SIG{__WARN__} = sub {push @warnings, @_};
    my $parsed = $parser->getoptionsfromarray(\@normalized, @specification);
    croak 'Usage: ' . join('', @warnings) unless $parsed;
    return (\@options, \@normalized, \%modes);
}

sub _print {
    my ($fh, $bytes) = @_;
    print {$fh} $bytes or croak "Cannot write command output: $!";
    $fh->flush         or croak "Cannot flush command output: $!";
}

sub _file_kind {
    my ($path) = @_;
    local $! = 0;
    my $regular = -f $path;
    return 'missing' if !defined($regular) && $! == ENOENT;
    return $regular ? 'regular' : 'other';
}

sub _report {
    my ($err, $input, $result, $verbose, $reasons, $api) = @_;
    for my $d (@{$result->diagnostics}) {
        next if $d->informational && !$verbose;
        my $location =
            defined($d->line)
            ? $d->line . (defined($d->column) ? ':' . $d->column : '')
            : ($d->rule eq 'MD302' ? 'byte ' : 'EOF byte ') . $d->byte_offset;
        _print(
            $err,
            encode(
                'UTF-8',
                "$input:$location: "
                    . $d->rule . ' '
                    . ($d->informational ? 'info' : $d->policy) . ': '
                    . $d->message . "\n"
            )
        );
        my $reason =
              $d->correction->{status} eq 'unavailable'
            ? $d->correction->{message}
            : $reasons->{$d->rule}{$api->_finding_key($d)};
        if (defined $reason) {
            _print($err, encode('UTF-8', '  Automated fix is not possible: ' . $reason . "\n"));
        }
    }
    if ($verbose) {
        my $number = 0;
        for my $changed (@{$result->iteration_log}) {
            ++$number;
            _print(
                $err,
                encode(
                    'UTF-8',
                    "$input: info: correction iteration $number: "
                        . ($changed ? 'changed' : 'unchanged') . "\n"
                )
            );
        }
        my $total = $result->attempts;
        _print(
            $err,
            encode(
                'UTF-8',
                "$input: info: $total correction iteration"
                    . ($total == 1 ? '' : 's')
                    . ' tried'
                    . ($total ? '' : ' (report-only; no correction iterations)') . ".\n"
            )
        );
    }
    _print($err, "$input: incomplete analysis; no output written.\n") if $result->incomplete;
    for my $edit (@{$result->edit_log}) {
        _print($err, encode('UTF-8', $edit->rule_id . ': ' . $edit->reason . "\n"));
    }
    _print($err, $result->diff) if length($result->diff);
    _print($err, "$input: exhausted ten correction attempts; partial output.\n")
        if $result->exhausted;
}
1;

=head1 NAME

Markdown::Tidy::CLI - command argument processing and reporting

=head1 METHODS

=head2 run(argv => \@arguments)

Run the command and return its exit status. Optional C<stdin>, C<stdout> and
C<stderr> handles let embedding command drivers own their streams; the public
formatter API accepts only paths and scalar references. C<pod_file> selects
the command POD for help. See L<mdtidy> for options and exit statuses.

=head2 Internal reporting

C<_print> checks writes and flushes so a buffered stdout error becomes status 3.
C<_parse> uses a private Getopt::Long parser and the Config boolean schema to
preserve long-option grammar and assignment order without consuming caller
arguments. Option values and post-delimiter filenames remain literal.
C<_report> sends snapshot diagnostics, edit reasons, diff and exhaustion or
incompleteness explanations to stderr after requested destination writes.

=cut
