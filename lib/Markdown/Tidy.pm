package Markdown::Tidy;

use strict;
use warnings;
use Moose;
use namespace::autoclean;
use Markdown::Tidy::Config;
use Markdown::Tidy::Document;
use Markdown::Tidy::Result;
use Markdown::Tidy::Diagnostic;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use IO::Any 0.09;
use Path::Tiny qw(path);
use File::Temp;
use Cwd ();
use Encode qw(encode FB_CROAK);

has config => (
    is      => 'ro',
    isa     => 'Markdown::Tidy::Config',
    lazy    => 1,
    default => sub {Markdown::Tidy::Config->new->resolve}
);
around BUILDARGS => sub {
    my ($orig, $class, @args) = @_;
    my $args = $class->$orig(@args);
    croak 'Usage: unknown constructor argument' if grep {$_ ne 'config'} keys %$args;
    return $args;
};
sub check {shift->_process('check', @_)}
sub tidy  {shift->_process('tidy',  @_)}

sub _require_ready {
    my ($self)  = @_;
    my $config  = $self->config->resolve;
    my $catalog = $config->registry->catalog;
    croak 'MD302 required byte gate is missing' unless exists $catalog->{MD302};
    my @pending = sort grep {
        ($_ eq 'MD302' || $config->policy_for($_) ne 'off')
            && $catalog->{$_}->implementation_status ne 'ready'
    } keys %$catalog;
    croak 'Usage: pending rules required: ' . join(', ', @pending) if @pending;
    return $catalog;
}

sub _process {
    my ($self, $operation, %args) = @_;
    croak 'Usage: source is required' unless exists $args{source};
    croak 'Usage: unknown argument'          if grep {!/\A(?:source|destination)\z/} keys %args;
    croak 'Usage: check rejects destination' if $operation eq 'check' && exists $args{destination};
    my %forms   = map {$_ => [$self->_io_form($_, $args{$_})]} keys %args;
    my $config  = $self->config->resolve;
    my $catalog = $self->_require_ready;
    my ($type, $source) = @{$forms{source}};
    my $bytes;

    if ($type eq 'string') {
        $bytes = ref($source) ? $$source : $source;
        croak 'Usage: source scalar must contain text' if !defined($bytes) || ref($bytes);
        $bytes = encode('UTF-8', $bytes, FB_CROAK)     if utf8::is_utf8($bytes);
    }
    else {
        my $ok = eval {
            croak "Not a regular source file $source" unless -f $source;
            my $fh = IO::Any->read([$source]);
            binmode($fh, ':raw') or croak "Cannot read raw source: $!";
            $bytes = '';
            while (1) {
                my $count = read($fh, my $part, 65536);
                croak "Cannot read source: $!" unless defined $count;
                last                           unless $count;
                $bytes .= $part;
            }
            close($fh) or croak "Cannot close source: $!";
            1;
        };
        croak "$operation source $source: $@" unless $ok;
    }
    my $gate = $catalog->{MD302}->$operation(
        source_bytes => \$bytes,
        params       => $config->params_for('MD302')
    );
    croak "$operation MD302: invalid gate payload/offset contract"
        unless ref($gate) eq 'HASH'
        && keys(%$gate) == 2
        && defined($gate->{valid_utf8})
        && !ref($gate->{valid_utf8})
        && $gate->{valid_utf8} =~ /\A[01]\z/
        && exists($gate->{byte_offset})
        && (
        $gate->{valid_utf8}
        ? !defined($gate->{byte_offset})
        : defined($gate->{byte_offset})
        && !ref($gate->{byte_offset})
        && $gate->{byte_offset} =~ /\A[0-9]+\z/
        && $gate->{byte_offset} < length($bytes)
        );
    unless ($gate->{valid_utf8}) {
        my $policy = $config->policy_for('MD302');
        my @before =
            $policy eq 'off'
            ? ()
            : (
            Markdown::Tidy::Diagnostic->new(
                rule        => 'MD302',
                policy      => $policy,
                message     => 'Invalid UTF-8 input.',
                line        => undef,
                column      => undef,
                byte_offset => $gate->{byte_offset},
                correction  => {status => 'not-requested', message => undef}
            )
            );
        my @after = @before;
        if (@after && $operation eq 'tidy') {
            $after[0] = Markdown::Tidy::Diagnostic->new(
                %{$before[0]->as_hash},
                correction => {
                    status  => $policy eq 'fix' ? 'unavailable' : 'not-permitted',
                    message => $policy eq 'fix'
                    ? 'Automatic repair is unavailable; choose the intended encoding or replacement text.'
                    : undef
                }
            );
        }
        return Markdown::Tidy::Result->new(
            original     => $bytes,
            output       => $bytes,
            incomplete   => 1,
            _before      => \@before,
            _diagnostics => \@after
        );
    }
    my ($doc, $result, $active);
    my $ok = eval {
        $doc = Markdown::Tidy::Document->new(
            bytes       => $bytes,
            protect_start => $config->global('protect-start'),
            protect_end => $config->global('protect-end'),
            source_path => $type eq 'file' ? path($source)->stringify         : undef,
            source_dir  => $type eq 'file' ? path($source)->parent->stringify : undef
        );
        my $before = $self->_findings($doc, 'before');
        my $after  = $before;
        my ($attempts, $exhausted) = (0, 0);
        my @iterations;
        if ($operation eq 'tidy') {
            my @rules = grep {$_->id ne 'MD302' && $config->policy_for($_->id) ne 'off'}
                @{$config->registry->ordered};
            my %availability;
            my $start = 0;
            for my $attempt (1 .. 10) {
                $attempts = $attempt;
                my $pass_bytes = $doc->bytes;
                my $restart    = 0;
                for (my $i = $start; $i < @rules; ++$i) {
                    my $rule = $rules[$i];
                    my $id   = $rule->id;
                    next unless $config->policy_for($id) eq 'fix';
                    $active = $id;
                    my $rule_bytes = $doc->bytes;
                    my $r          = $doc->_with_rule_context(
                        operation => 'tidy',
                        policy    => 'fix',
                        rule_id   => $id,
                        code      => sub {
                            $rule->tidy(
                                document => $doc,
                                params   => $config->params_for($id),
                                config   => $config
                            );
                        }
                    );
                    croak "$id tidy must return diagnostics and action"
                        unless ref($r) eq 'HASH'
                        && ref($r->{diagnostics}) eq 'ARRAY';
                    my @current =
                        map {$self->_diagnostic($_, $id, $doc, 'after')} @{$r->{diagnostics}};
                    $availability{$id} = {
                        revision => $doc->revision,
                        reasons  => {
                            map  {$self->_finding_key($_) => $_->correction->{message}}
                            grep {$_->correction->{status} eq 'unavailable'} @current
                        }
                    };
                    my $action = $r->{action} // 'continue';
                    croak "$id unknown scheduler action"
                        if ref($action)
                        || $action !~ /\A(?:continue|rerun-self|re-run)\z/;
                    if ($action ne 'continue' && $doc->bytes ne $rule_bytes) {
                        $restart = $action eq 'rerun-self' ? $i : 0;
                        last;
                    }
                }
                $active = undef;
                $after  = $self->_findings($doc, 'after', \%availability);
                push @iterations, $doc->bytes ne $pass_bytes ? 1 : 0;
                my $remaining_fix = grep {!$_->informational && $_->policy eq 'fix'} @$after;
                last unless $remaining_fix;
                last if $doc->bytes eq $pass_bytes;
                if ($attempts == 10) {$exhausted = 1; last}
                $start = $restart;
            }
            unless ($exhausted) {
                $after = [
                    map {
                        $_->correction->{status} eq 'exhausted'
                            ? Markdown::Tidy::Diagnostic->new(
                            %{$_->as_hash},
                            correction => {
                                status  => 'unavailable',
                                message => 'No safe correction changed this finding'
                            }
                            )
                            : $_
                    } @$after
                ];
            }
        }
        $result = Markdown::Tidy::Result->new(
            original     => $bytes,
            output       => $doc->bytes,
            attempts     => $attempts,
            exhausted    => $exhausted,
            _before      => $before,
            _diagnostics => $after,
            _edits       => $doc->edit_log,
            _iterations  => \@iterations
        );
        1;
    };
    unless ($ok) {
        my $error = $@;
        $doc->_rollback if $doc;
        croak "$operation " . ($active // 'analysis') . ": $error";
    }
    if (exists $args{destination}) {
        my $ok = eval {$self->_write($args{destination}, $result->output); 1};
        unless ($ok) {my $error = $@; $doc->_rollback; croak "$operation destination: $error"}
    }
    return $result;
}

sub _assessment {
    my ($self, $result, $source) = @_;
    return {} if $result->incomplete;
    my ($type, $file) = $self->_io_form('source', $source);
    my %reasons;
    for my $rule (@{$self->config->registry->ordered}) {
        my $id = $rule->id;
        next if $id eq 'MD302' || $self->config->policy_for($id) ne 'fix';
        next unless grep {$_->rule eq $id && !$_->informational} @{$result->diagnostics};
        my $doc = Markdown::Tidy::Document->new(
            bytes       => $result->original,
            protect_start => $self->config->global('protect-start'),
            protect_end => $self->config->global('protect-end'),
            source_path => $type eq 'file' ? path($file)->stringify         : undef,
            source_dir  => $type eq 'file' ? path($file)->parent->stringify : undef
        );
        my $assessment = $doc->_with_rule_context(
            operation => 'tidy',
            policy    => 'fix',
            rule_id   => $id,
            code      => sub {
                my $method = $rule->can('assess') ? 'assess' : 'tidy';
                $rule->$method(
                    document => $doc,
                    params   => $self->config->params_for($id),
                    config   => $self->config
                );
            }
        );
        # A fallback tidy may edit its private copy. Its resulting locations
        # cannot explain the original snapshot, even if edits restore bytes.
        next if $doc->revision;
        croak "$id assessment must return diagnostics"
            unless ref($assessment) eq 'HASH' && ref($assessment->{diagnostics}) eq 'ARRAY';
        for my $raw (@{$assessment->{diagnostics}}) {
            my $d = $self->_diagnostic($raw, $id, $doc, 'after');
            $reasons{$id}{$self->_finding_key($d)} = $d->correction->{message}
                if !$d->informational && $d->correction->{status} eq 'unavailable';
        }
    }
    return \%reasons;
}

sub _write {
    my ($self, $destination, $bytes) = @_;
    my ($type, $path) = $self->_io_form('destination', $destination);
    if ($type eq 'string') {$$path = $bytes; return}
    croak 'Usage: destination must be a local file or scalar reference' unless $type eq 'file';
    my $temp = File::Temp->new(
        TEMPLATE => '.mdtidy-XXXXXXXX',
        DIR      => path($path)->parent->stringify,
        UNLINK   => 1
    );
    $temp->close or croak "Cannot close temporary destination $path: $!";
    my $fh = IO::Any->write([$temp->filename]);
    binmode($fh, ':raw') or croak "Cannot set raw destination $path: $!";
    print {$fh} $bytes   or croak "Cannot write destination $path: $!";
    close $fh            or croak "Cannot close destination $path: $!";
    my $mode = -e $path ? (stat($path))[2] & 07777 : 0666 & ~umask;
    chmod($mode, $temp->filename)  or croak "Cannot preserve destination permissions $path: $!";
    rename($temp->filename, $path) or croak "Cannot replace destination $path: $!";
}

sub _io_form {
    my ($self, $key, $value) = @_;
    $value = $value->stringify if blessed($value) && $value->isa('Path::Tiny');
    croak "Usage: invalid $key argument; handles and I/O objects are unsupported"
        if !defined($value)
        || blessed($value)
        || (ref($value) && ref($value) ne 'SCALAR' && ref($value) ne 'ARRAY')
        || ref(\$value) eq 'GLOB';
    if (ref($value) eq 'ARRAY') {
        croak "Usage: invalid $key path components"
            if !@$value
            || grep {!defined($_) || ref($_) || /\0/} @$value;
    }
    my ($type, $proper) = IO::Any->_guess_what($value);
    croak "Usage: $key must be a local file or scalar reference"
        unless $type eq 'file'
        || ($type eq 'string'
        && ($key eq 'source' || ref($proper) eq 'SCALAR'));
    if ($type eq 'file') {
        croak "Usage: invalid $key path" unless length($proper) && $proper !~ /\0/;
        my $given = $proper;
        my $p     = path($proper);
        $p = $p->absolute unless $proper =~ /\A[a-zA-Z]:[\\\/]/ || $p->is_absolute;
        my $vol = $p->volume;
        $vol = $1 if !length($vol) && $p->stringify =~ /\A([a-zA-Z]:)/;
        my @raw_parts = split m{[/\\]}, $p->stringify;
        my @parts;
        for my $part (@raw_parts) {
            next if $part eq '' || $part eq '.' || (defined $vol && length $vol && $part eq $vol);
            if   ($part eq '..') {pop @parts}
            else                 {push @parts, $part}
        }
        my $root = (defined $vol && length $vol) ? "$vol/" : "/";
        $proper = path($root)->child(@parts)->stringify;
        if ($key eq 'destination') {
            if (-l $proper) {
                $proper = Cwd::realpath($proper);
                croak "Usage: destination symlink $given cannot be resolved: $!"
                    unless defined $proper;
            }
            croak "Usage: destination must be an absent or regular file"
                if -e $proper && !-f $proper;
        }
    }
    return ($type, $proper);
}

sub _findings {
    my ($self, $doc, $stage, $availability) = @_;
    $availability //= {};
    my $config = $self->config;
    my @findings;
    for my $rule (@{$config->registry->ordered}) {
        my $id     = $rule->id;
        my $policy = $config->policy_for($id);
        next if $id eq 'MD302' || $policy eq 'off';
        my $list = eval {$rule->check(document => $doc, params => $config->params_for($id))};
        croak "$id check: $@" if $@;
        croak "$id check must return diagnostic array" unless ref($list) eq 'ARRAY';
        my @current;
        for my $d (@$list) {
            next if $id ne 'MD308' && $doc->is_protected_line(
                blessed($d) ? $d->line : $d->{line});
            my $finding = $self->_diagnostic($d, $id, $doc, $stage);
            my $known   = $availability->{$id};
            if (   $stage eq 'after'
                && $finding->correction->{status} eq 'exhausted'
                && $known
                && $known->{revision} == $doc->revision) {
                my $reason = $known->{reasons}{$self->_finding_key($finding)};
                $finding = Markdown::Tidy::Diagnostic->new(%{$finding->as_hash},
                    correction => {status => 'unavailable', message => $reason})
                    if defined $reason;
            }
            push @current, $finding;
        }
        push @findings, sort {
                   (defined($a->line) ? $a->line : 1e20) <=> (defined($b->line) ? $b->line : 1e20)
                || (defined($a->column) ? $a->column : 1e20)
                <=> (defined($b->column) ? $b->column : 1e20)
                || ($a->byte_offset // 0) <=> ($b->byte_offset // 0)
                || $a->message cmp $b->message
        } @current;
    }
    return \@findings;
}

sub _finding_key {
    my ($self, $finding) = @_;
    return join("\0",
        map {defined($_) ? $_ : ''}
            ($finding->line, $finding->column, $finding->byte_offset, $finding->message));
}

sub _diagnostic {
    my ($self, $d, $id, $doc, $stage) = @_;
    my $policy = $self->config->policy_for($id);
    $d = $d->as_hash if blessed($d) && $d->isa('Markdown::Tidy::Diagnostic');
    croak "$id invalid diagnostic" unless ref($d) eq 'HASH';
    my %allowed =
        map {$_ => 1} qw(rule line column policy message correction byte_offset informational);
    croak "$id invalid diagnostic fields" if grep {!$allowed{$_}} keys %$d;
    croak "$id invalid diagnostic identity" unless ($d->{rule} // '') eq $id;
    croak "$id invalid diagnostic message"
        unless defined($d->{message})
        && !ref($d->{message})
        && length($d->{message})
        && $d->{message} !~ /\n\z/;

    for my $field (qw(line column)) {
        croak "$id invalid diagnostic $field"
            unless exists($d->{$field})
            && (
            !defined($d->{$field})
            || (!ref($d->{$field})
                && $d->{$field} =~ /\A[1-9][0-9]*\z/)
            );
    }
    croak "$id invalid diagnostic boundary"
        if !defined($d->{line})
        && (defined($d->{column})
        || !exists($d->{byte_offset})
        || !defined($d->{byte_offset})
        || ref($d->{byte_offset})
        || $d->{byte_offset} !~ /\A[0-9]+\z/
        || $d->{byte_offset} != length($doc->bytes));
    croak "$id invalid diagnostic physical byte offset"
        if defined($d->{line}) && exists($d->{byte_offset});
    my $correction = $d->{correction};
    croak "$id invalid diagnostic correction"
        unless ref($correction) eq 'HASH'
        && keys(%$correction) == 2
        && exists($correction->{status})
        && exists($correction->{message})
        && defined($correction->{status})
        && !ref($correction->{status})
        && $correction->{status} =~ /\A(?:not-requested|not-permitted|unavailable|exhausted)\z/
        && (
        $correction->{status} eq 'unavailable'
        ? defined($correction->{message})
            && !ref($correction->{message})
            && length($correction->{message})
        : !defined($correction->{message})
        );
    my %h = %$d;
    croak "$id invalid diagnostic informational flag"
        if exists($h{informational})
        && (!defined($h{informational})
        || "$h{informational}" !~ /\A[01]\z/);
    $h{informational} = $h{informational} ? 1 : 0 if exists $h{informational};
    $h{rule}          = $id;
    $h{policy}        = $policy;
    my $unavailable =
           $stage eq 'after'
        && $policy eq 'fix'
        && ref($h{correction}) eq 'HASH'
        && ($h{correction}{status} // '') eq 'unavailable';
    $h{correction} = {
          status => $stage eq 'before' || $h{informational} ? 'not-requested'
        : $policy ne 'fix' ? 'not-permitted'
        : $unavailable     ? 'unavailable'
        : 'exhausted',
        message => $unavailable ? $h{correction}{message} : undef
    };
    return Markdown::Tidy::Diagnostic->new(%h);
}

our $VERSION = '0.001';

sub version {
    return $VERSION;
}

__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy - Markdown checking and correction API

=head1 SYNOPSIS

    my $config = Markdown::Tidy::Config->new(
        noprofile => 1, argv => ['--MD001=error'],
    )->resolve;

Interface with the supported L<IO::Any> path and scalar forms:

    my $mdtidy = Markdown::Tidy->new(
        config => $config,
    );
    my $result_check = $mdtidy->check(
        source => \$markdown,
    );
    my $result_tidy = $mdtidy->tidy(
        source => \$markdown,
    ) unless $result_check->is_valid;

    my $result = $mdtidy->tidy(
        source => \$markdown,
        destination => \$formatted,
    );

    my $file_result = $mdtidy->tidy(
        source      => ['docs', 'input.md'],
        destination => ['build', 'formatted.md'],
    );

Both C<check> and C<tidy> return L<Markdown::Tidy::Result> objects on normal
completion. Only C<tidy> may apply corrections, and only for rules configured
as C<fix>. C<$config> is the effective configuration returned by
L<Markdown::Tidy::Config/resolve>.

=head1 DESCRIPTION

Markdown::Tidy checks Markdown and applies configured corrections through this
Perl API and the C<mdtidy> command. L<Markdown::Tidy::Rules/CATALOG> lists the
rules and links to their behavior, parameters, and correction limits.

The engine resolves configuration, validates raw bytes with MD302, analyzes
decodable source with Base, runs enabled rules,
and returns diagnostics. Calling C<tidy> explicitly requests corrections,
followed by analysis of the resulting document. Source-range edits preserve
untouched content without regenerating the document from an AST.
MD302 returns byte validity and the invalid offset to the engine. The engine,
not the rule, constructs the incomplete public Result when the gate fails.

Before source or destination I/O, the engine checks implementation availability
for MD302 and every enabled ordinary rule. An unavailable implementation throws
a usage/configuration exception before reading input; no Result is returned.

For MD303, the source file's directory is the base for local link and image
destinations. Preserve it across tidy passes and output to a different path.
Skip MD303 when the source directory cannot be determined; stdin and scalar
content do not acquire a base from the working directory or destination. See
L<Markdown::Tidy::Rule::MD303> for destination resolution and exclusions.

MD304 is opt-in and has no automatic fix. Configure C<MD304=error> and
C<MD304-schema=skill> to check skill metadata, including the parent-directory
name. Its default C<yaml> schema checks front-matter structure only. See
L<Markdown::Tidy::Rule::MD304> for constraints and unknown-directory behavior.

MD305 is opt-in and checks local Markdown heading fragments using an explicit
project slug convention. Same-document links use the current source revision;
external Markdown files are read-only targets. It never guesses a replacement
anchor. See L<Markdown::Tidy::Rule::MD305> for resolution and ID generation.

MD306 and MD307 are separate opt-in rules for fenced code. MD306 reports JSON
and YAML validity without rewriting code. MD307 validates selected JSON itself
before a content-only formatting edit, including when MD306 is disabled.
YAML and Perl formatting are unsupported. See
L<Markdown::Tidy::Rule::MD306> and L<Markdown::Tidy::Rule::MD307>.

=head1 PROTECTED REGIONS

Keep imported or generated Markdown verbatim by enclosing it in top-level
marker lines:

    <!-- prettier-ignore-start -->
    ... retained bytes ...
    <!-- prettier-ignore-end -->

The markers and all bytes between them are preserved in every output mode,
including whitespace, line endings and a missing final newline. Ordinary rules
neither diagnose protected lines nor use their headings or list styles to
infer document conventions. Outside diagnostics retain their actual source
positions, and edit history uses actual byte offsets. MD302 still validates
the entire input as UTF-8 before protection is recognized.

Markers match literal strings on their own physical lines, with up to three
leading ASCII spaces and optional trailing spaces or tabs. Markers in existing
fences, list/quote continuations, indented code or terminated initial YAML front
matter are ordinary content. Inside a region, only marker matching runs;
payload Markdown cannot hide the closing marker. No blank line is required by
mdtidy. Prettier uses the same default spellings but requires a blank line
before each marker; include those blanks when using both tools.

C<--protect-start=STRING> and C<--protect-end=STRING> configure the literal
spellings through the CLI, profiles or Config argv. Values must be nonempty,
distinct single-line strings without NUL or surrounding spaces/tabs. When a
custom marker also opens Markdown syntax, an eligible marker takes precedence
over new syntax. Already-active fences and terminated initial YAML take
precedence over marker recognition, including a custom C<---> at line 1.

MD308 reports stray ends, nested starts and unmatched outer starts. Nested
starts increase the depth; protection ends at the matching outer end. An
unmatched outer start protects through EOF. A stray end protects its own line.
MD308 has no automatic repair; disabling it suppresses these findings but
never disables protection. C<--all=off> also retains protection.

Headings in regions remain MD305 anchor targets, with code fences inside each
region interpreted locally for anchor extraction. Such fences cannot hide
outside headings. Protected reference definitions remain usable by outside
links; links originating inside regions are not checked. Ordinary constructs
are never reflowed across region boundaries. MD041 uses the first unprotected
nonblank body line when regions are present and accepts a fully protected body.

=head1 METHODS

=head2 version

Return the distribution version string. Can be called as a class or instance
method.

=head2 new(config => $config)

Construct an instance with shared configuration for subsequent calls. Each
instance retains its own configuration; document state and diagnostics belong
to individual calls. C<config> accepts the immutable effective configuration
returned by L<Markdown::Tidy::Config/resolve>. If omitted, resolve the usual
defaults and profile. Validate configuration before document input or output.

=head2 check(source => $source)

Analyze the source and return a L<Markdown::Tidy::Result> without corrections
or destination writes. A prior call is not required before calling C<tidy>.
The contract rejects C<destination> on C<check> rather than silently
ignoring an output request.

=head2 tidy(source => $source, destination => $destination)

Analyze the source, apply permitted corrections, and return a
L<Markdown::Tidy::Result> describing the resulting document. C<destination>
is optional. Without it, corrected content is available through the
result C<output> accessor and no external destination is written.

With a destination, write the corrected content through L<IO::Any>. An
incomplete MD302 result never writes a destination. A tidy
result may still contain violations when a rule only reports or an automated
fix is unavailable. Each call analyzes its own source; it does not reuse the
document from a previous C<check> call.

Rules may request continuation, a self-retry, or a restart. Tidying always
post-checks the resulting document and retries while C<fix> findings remain, up to
the limit of 10. See L<Markdown::Tidy::Rules> for the shared retry
budget and counting details. Exhaustion returns remaining violations in an
invalid result.

=head1 SOURCE AND DESTINATION

Both arguments accept the selected L<IO::Any> path and scalar forms, following
the I/O argument convention of L<JSON::Util>: filenames, local file URIs,
arrays of path components, and scalar references. Filehandles and I/O objects
are rejected before they are read or written.
An array reference denotes a path, not an array of Markdown lines.

Use a scalar reference for literal Markdown, especially single-line or empty
content. IO::Any guesses whether a bare string is text or a filename; it does
not know Markdown syntax. For example, C<source =E<gt> \$markdown> explicitly
passes content, whereas C<source =E<gt> ['notes.md']> explicitly supplies a path.

The method selects checking versus correction. Omitting C<destination> from
C<tidy> means in-memory correction, not check-only. Per-rule C<fix> settings
alone cannot authorize writes. Snapshot input before processing; reading never
modifies it. Source and destination may be the same file or scalar. Once
processing completes without a fatal error, atomically replace a named file
destination or assign the output bytes to the destination scalar. A file
destination must be absent or an existing regular file; a directory is
rejected. A symlink destination is resolved with C<Cwd::realpath>, and the
resolved path must meet the same rule. The resolved file is replaced, with the
temporary file in its directory, and the symlink itself stays in place. A
dangling symlink creates its target; a symlink whose target directory does not
exist is a usage error. Fatal processing errors leave destinations untouched.
A nonfatal invalid or exhausted result may still write its partial output when
requested.

The API supports local files and scalar content. CLI stdin/stdout syntax
is a separate contract: the CLI buffers stdin into scalar content and writes
the Result output to stdout itself. Public stream ownership/position semantics
are unnecessary. A stdout write failure may leave partial emitted bytes.

Library calls do not consume the caller's C<@ARGV> or print diagnostics
implicitly. Separate instances retain independent configuration. The command
provides C<--output> and C<--inplace> behavior on top of the library I/O contract.
The public API does not forward arbitrary IO::Any options.
File replacement follows the destination contract rather than user-selected
locking or write modes.

=head1 RULE POLICIES

=over 4

=item off

Disable the rule.

=item warn

Report violations as warnings without correcting them.

=item error

Report violations as errors without correcting them.

=item fix

Report violations in C<check>. When C<tidy> is called,
apply supported corrections. If correction is unavailable, explain the
violation and why automated fixing is not possible; preserve the affected
source. Other independently valid edits may still be considered.

=back

=head1 RESULT AND DIAGNOSTICS

Return a L<Markdown::Tidy::Result> object with C<is_valid>, C<output>,
C<diagnostics>, C<diagnostics_before>, C<edit_log>, and C<diff>. Result validity
is distinct from process exit status. See that class for the complete contract.

A diagnostic contains a rule ID, location, configured policy, explanatory message,
and correction outcome. Diagnostic locations refer to the checked source
snapshot. The engine records rule edits as they are applied, using
revision-relative byte ranges and replacement bytes. The edit
log explains rule attribution; a unified diff from original input to final
output represents the final textual change. The diff does not record rule
attribution. See L<Markdown::Tidy::Result/CHANGE REPORTING>.
Each edit's reason describes its change in the before-edit snapshot; it is not
a historical original/final line mapping. Edits use
zero-based half-open byte offsets and the before-revision; diagnostic positions
belong to their own checked snapshot. Numeric diagnostic lines and character
columns are one-based, not byte or display-cell counts. Remaining C<fix>
violations have error severity. L<Markdown::Tidy::Result/as_hash> defines the
JSON-ready reporting projection; the fixture guide defines diagnostic fields.
MD302 reports invalid bytes by zero-based byte offset, with no invented
character column; an incomplete result is never valid, even for C<off> or
C<warn>. See L<Markdown::Tidy::Result>.

Illustrative user-facing diagnostic for an unavailable correction:

    notes.md:4: MD040 Fenced code block has no language.
    Automated fix is not possible: the intended language is unknown.

=head1 ENCODING AND SOURCE FIDELITY

Preserve source bytes outside approved edits. File input is raw
bytes; encode caller-supplied Perl character strings as UTF-8 before analysis.
MD302 stops on invalid UTF-8 before Base or other rules run. Explicit
byte-to-character mapping keeps diagnostic columns independent of byte edit
offsets. MD009 defaults to removing trailing spaces outside fenced payloads,
including two-space hard breaks; non-exempt trailing whitespace inside fenced
payloads is reported with an unavailable correction and retained. MD047 defaults
to normalizing CRLF and CR to LF and enforcing a
final LF for nonempty files. These are rule-owned edits during C<tidy>, not
implicit changes during C<check> or source loading.

=head1 ERRORS

Use C<Carp::croak> for invalid arguments/configuration, I/O failures, and
internal processing failures. Include a useful filename, rule ID, revision,
or byte range where applicable. A fatal Base failure or stale/invalid Edit
aborts the whole document: discard tentative changes and produce no destination
write or Result. Rules apply individual edits through
L<Markdown::Tidy::Document/apply_edit($edit)>, never competing edit batches.

Markdown violations, unavailable fixes, and ten-attempt exhaustion return
Results. There is no separate correction-cycle detector: oscillation uses the
same budget as unchanged invalid input. Invalid UTF-8 returns an incomplete
MD302 Result with unchanged bytes and no write. The CLI maps usage/configuration
exceptions to status 2 and operational exceptions to status 3; MD302 incomplete
analysis also gives status 3. The library does not print errors implicitly.

=head1 ENGINE INTERNALS

C<_process> owns one operation's snapshot, byte gate, transaction and final
destination commit. C<_require_ready> checks mandatory MD302 and enabled-rule
availability before document I/O; the CLI uses the same gate before stdin.
C<_io_form> validates the supported IO::Any forms without opening streams;
C<_write> commits complete bytes by final scalar assignment or same-directory
temporary file and rename, preserving existing destination permissions.

C<_findings> gathers read-only checks in registry order. C<_diagnostic>
validates current-snapshot findings and constructs immutable projections with
the effective policy and operation-specific correction status.
C<_finding_key> matches a residual finding with a tidy-only unavailable reason
only within the same source revision; later byte edits invalidate that metadata.

=head1 SEE ALSO

L<Markdown::Tidy::Result>, L<Markdown::Tidy::Config>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Edits>, L<IO::Any>, L<JSON::Util>

Other tools that check or format Markdown:

=over

=item *

L<mdl|https://github.com/markdownlint/markdownlint>: the Ruby linter whose rules C<mdtidy> follows

=item *

L<markdownlint|https://github.com/DavidAnson/markdownlint>: Node.js linter library

=item *

L<markdownlint-cli2|https://github.com/DavidAnson/markdownlint-cli2>: command line for the Node.js markdownlint, with C<--fix>

=item *

L<rumdl|https://github.com/rvben/rumdl>: linter and formatter written in Rust

=item *

L<mado|https://github.com/akiomik/mado>: linter written in Rust

=item *

L<PyMarkdown|https://github.com/jackdewinter/pymarkdown>: Python linter with a fix mode

=item *

L<remark-lint|https://github.com/remarkjs/remark-lint>: lint plugins for the JavaScript Markdown processor remark

=item *

L<mdformat|https://github.com/hukkin/mdformat>: opinionated CommonMark formatter written in Python

=item *

L<Prettier|https://prettier.io/>: opinionated code formatter that also formats Markdown

=back

=head1 AUTHOR

Romaya <romaya@jkelab.com>

=head1 CONTRIBUTORS

The following people contributed code, patches, bug reports, questions, and
suggestions (in no particular order):

    Jozef Kutej

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Romaya.

This is free software, licensed under the MIT (X11) License. See the
F<LICENSE> file of the distribution.

=cut
