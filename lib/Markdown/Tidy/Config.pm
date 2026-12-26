package Markdown::Tidy::Config;
use Moose;
use namespace::autoclean;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Path::Tiny   qw(path);
use Encode       qw(decode FB_CROAK);
use Storable       qw(dclone);
use Markdown::Tidy::Rules;
use Markdown::Tidy::Util::Schema;

has registry         => (is => 'ro', default => sub {Markdown::Tidy::Rules->new});
has _input           => (is => 'ro', isa     => 'HashRef', required => 1);
has _resolved        => (is => 'rw', default => 0);
has _values          => (is => 'rw');
has _profile_path    => (is => 'rw');
has _profile_content => (is => 'rw');
has _warnings        => (is => 'ro', default => sub {[]});

around BUILDARGS => sub {
    my ($orig, $class, @args) = @_;
    my %a = @args == 1 && ref($args[0]) eq 'HASH' ? %{$args[0]} : @args;
    croak "Unknown constructor option $_"
        for grep {!/\A(?:argv|profile|noprofile|registry)\z/} keys %a;
    croak 'Invalid argv: expected an array' if exists($a{argv}) && ref($a{argv}) ne 'ARRAY';
    my $registry = delete $a{registry};
    if (exists($a{profile}) && blessed($a{profile}) && $a{profile}->isa('Path::Tiny')) {
        $a{profile} = $a{profile}->stringify;
    }
    $a{argv} = [@{$a{argv} || []}];
    $a{cwd}  = Path::Tiny->cwd->stringify;
    return {_input => \%a, defined($registry) ? (registry => $registry) : ()};
};

sub _read_profile {
    my ($path) = @_;
    my $p = path($path);
    croak "Unreadable profile $path" unless $p->is_file && -r $path;
    my $bytes = eval { $p->slurp_raw };
    croak "Cannot read profile $path: $!" if $@;
    my $text = eval {decode('UTF-8', $bytes, FB_CROAK)};
    croak "$path: invalid UTF-8 profile" if $@;
    return $text;
}

sub profile_tokens {
    my ($class, $text, $source) = @_;
    $source //= '<profile>';
    my @tokens;
    my $line_no = 0;
    for my $line (split /\r\n|\r|\n/, $text, -1) {
        ++$line_no;
        my (@words, $word, $quote, $escape, $started);
        $word = '';
        for my $char (split //, $line) {
            if ($escape) {$word .= $char; $escape = 0; next}
            if ($char eq '\\') {$escape = 1; $started = 1; next}
            if ($quote) {
                if ($char eq $quote) {$quote = undef}
                else                 {$word .= $char}
                next;
            }
            last if $char eq '#';
            if ($char eq "'" || $char eq '"') {$quote = $char; $started = 1; next}
            if ($char =~ /[\t ]/) {
                if ($started) {push @words, $word; $word = ''; $started = 0}
            }
            else {$word .= $char; $started = 1}
        }
        croak "$source line $line_no: Invalid profile quoting or continuation" if $quote || $escape;
        push @words, $word if $started;
        # Parse each physical line separately so a missing value cannot borrow
        # a token from the next line.
        push @tokens, map {[$_, "$source line $line_no"]} @words;
        push @tokens, [undef, "$source line $line_no"] if @words;
    }
    return \@tokens;
}

sub _is_boolean_option {
    my ($self, $name) = @_;
    $name = lc $name;
    return 1 if $name eq 'noprofile';
    my ($id, $param) = $name =~ /\A(md[0-9]{3})-(.+)\z/;
    return 0 unless $id;
    my $rule = $self->registry->catalog->{uc $id};
    return
           $rule
        && exists($rule->parameter_schema->{$param})
        && $rule->parameter_schema->{$param}{type} eq 'boolean' ? 1 : 0;
}

sub _apply_options {
    my ($self, $tokens, $values, $selection, $profile) = @_;
    my $catalog = $self->registry->catalog;
    for (my $i = 0; $i < @$tokens; ++$i) {
        my ($token, $where) = @{$tokens->[$i]};
        next unless defined $token;
        croak "Invalid configuration option $token at $where"
            unless $token =~ /\A--([A-Za-z0-9-]+)(?:=(.*))?\z/s;
        my ($name, $v) = (lc($1), $2);
        my $negated = $name =~ s/\Ano-//;
        my $boolean = $self->_is_boolean_option($name);
        my ($id, $param) = $name =~ /\A(md[0-9]{3})(?:-(.+))?\z/;
        $id = uc $id if defined $id;
        croak "Invalid negated option $token at $where" if $negated && (!$boolean || defined $v);

        if (!defined $v) {
            if (  !$negated
                && $i + 1 < @$tokens
                && defined($tokens->[$i + 1][0])
                && $tokens->[$i + 1][0] !~ /\A--/) {
                $v = $tokens->[++$i][0];
            }
            elsif ($boolean) {$v = $negated ? 'false' : 'true'}
            else             {croak "Invalid missing value for $token at $where"}
        }
        if ($name eq 'profile' || $name eq 'noprofile') {
            croak "Invalid profile selection in configuration profile at $where" if $profile;
            $selection->{$name} =
                $name eq 'noprofile'
                ? Markdown::Tidy::Util::Schema::validate({type => 'boolean'}, $v, $where)
                : $v;
        }
        elsif ($name eq 'all' || ($id && !defined $param)) {
            croak "Invalid policy at $where" unless $v =~ /\A(?:off|warn|error|fix)\z/;
            croak "Unknown rule $id at $where" if $id && !exists($catalog->{$id});
            $values->{rules}{$_}{policy} = $v for $name eq 'all' ? keys %$catalog : ($id);
        }
        elsif ($id) {
            croak "Unknown rule $id at $where" unless exists $catalog->{$id};
            my $schema = $catalog->{$id}->parameter_schema;
            croak "Unknown parameter $id-$param at $where" unless exists $schema->{$param};
            $values->{rules}{$id}{params}{$param} =
                Markdown::Tidy::Util::Schema::validate($schema->{$param}, $v,
                "$where ($id-$param)");
            push @{$self->_warnings},
                'MD013-code-blocks=false is deprecated; use ignore-code-blocks=true.'
                if $id eq 'MD013' && $param eq 'code-blocks' && $v eq 'false';
        }
        elsif ($name eq 'config-version') {
            croak "Unsupported configuration version at $where" unless $v eq '1';
        }
        elsif ($name eq 'protect-start' || $name eq 'protect-end') {
            my $decoded = eval {utf8::is_utf8($v) ? $v : decode('UTF-8', $v, FB_CROAK)};
            croak "Invalid $name marker at $where"
                if $@ || !defined($decoded) || $decoded =~ /\A\s*\z/
                || $decoded =~ /[\r\n\0]/ || $decoded =~ /\A[ \t]|[ \t]\z/;
            $values->{globals}{$name} = $decoded;
        }
        else {croak "Unknown configuration option $token at $where"}
    }
}

sub resolve {
    my ($self) = @_;
    return $self if $self->_resolved;
    @{$self->_warnings} = ();
    my $values = {
        globals => {'config-version' => 1, 'max-attempts' => 10,
            'protect-start' => '<!-- prettier-ignore-start -->',
            'protect-end' => '<!-- prettier-ignore-end -->'},
        rules   => {}
    };
    my $catalog = $self->registry->catalog;
    for my $id (keys %$catalog) {
        my $schema = $catalog->{$id}->parameter_schema;
        $values->{rules}{$id} = {
            policy => $catalog->{$id}->default_policy,
            params => {
                map {
                    $_ => Markdown::Tidy::Util::Schema::validate(
                        $schema->{$_},
                        $schema->{$_}{default},
                        "$id-$_ default", 1
                    )
                } keys %$schema
            }
        };
    }
    my $input     = $self->_input;
    my $explicit  = [map {[$_, '<explicit options>']} @{$input->{argv}}];
    my %selection = map {exists($input->{$_}) ? ($_ => $input->{$_}) : ()} qw(profile noprofile);
    $self->_apply_options($explicit, dclone($values), \%selection, 0);
    @{$self->_warnings} = ();
    croak 'profile and noprofile are mutually exclusive'
        if $selection{noprofile} && exists $selection{profile};
    my $path;

    unless ($selection{noprofile}) {
        if (exists $selection{profile}) {
            my $p = $selection{profile};
            $path = (blessed($p) && $p->isa('Path::Tiny')) ? $p->stringify : $p;
        }
        else {
            my $dir = path($input->{cwd});
            while (1) {
                my $candidate = $dir->child('.mdtidyrc');
                if ($candidate->is_file && -r $candidate) {$path = $candidate->stringify; last}
                my $parent = $dir->parent;
                last if $parent->stringify eq $dir->stringify;
                $dir = $parent;
            }
            if (!defined($path) && defined($ENV{MDTIDY})) {
                my $p = path($ENV{MDTIDY});
                $path = $p->is_dir ? $p->child('.mdtidyrc')->stringify : $p->stringify;
                croak 'Unreadable MDTIDY profile' unless -f $path && -r $path;
            }
            unless (defined $path) {
                for my $candidate (
                    defined($ENV{HOME}) ? path($ENV{HOME})->child('.mdtidyrc')->stringify : (),
                    '/usr/local/etc/mdtidyrc', '/etc/mdtidyrc') {
                    if (-f $candidate && -r $candidate) {$path = $candidate; last}
                }
            }
        }
    }
    if (defined $path) {
        $path = path($path)->absolute($input->{cwd})->stringify;
        my $text = _read_profile($path);
        $self->_apply_options(__PACKAGE__->profile_tokens($text, $path), $values, {}, 1);
        $self->_profile_path($path);
        $self->_profile_content($text);
    }
    $self->_apply_options($explicit, $values, {}, 0);
    croak 'Protection markers must be distinct'
        if $values->{globals}{'protect-start'} eq $values->{globals}{'protect-end'};
    $self->_values($values);
    $self->_resolved(1);
    return $self;
}

sub policy_for {
    my ($self, $id) = @_;
    $self->resolve;
    croak "Unknown rule $id" unless exists $self->_values->{rules}{$id};
    return $self->_values->{rules}{$id}{policy};
}

sub params_for {
    my ($self, $id) = @_;
    $self->policy_for($id);
    return dclone($self->_values->{rules}{$id}{params});
}

sub global {
    my ($self, $name) = @_;
    $self->resolve;
    croak "Unknown global $name" unless exists $self->_values->{globals}{$name};
    return $self->_values->{globals}{$name};
}
sub as_hash         {$_[0]->resolve; dclone($_[0]->_values)}
sub warnings        {$_[0]->resolve; [@{$_[0]->_warnings}]}
sub profile_path    {$_[0]->resolve; $_[0]->_profile_path}
sub profile_content {$_[0]->resolve; $_[0]->_profile_content}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Config - profile discovery and effective configuration

=head1 SYNOPSIS

    my $resolver = Markdown::Tidy::Config->new(
        profile => $profile_path,
        argv    => \@options,
    );
    my $config = $resolver->resolve;

=head1 DESCRIPTION

Markdown::Tidy::Config resolves one immutable effective configuration for the
CLI or library. Built-in defaults are applied first, one selected profile is
applied second, and explicit options are applied last. The last assignment to
an option within one layer wins.

Profiles contain data only. They cannot execute Perl, load custom code, select
input or output files, or invoke informational commands.

=head1 PROFILE DISCOVERY

C<--noprofile> disables discovery. C<--profile FILE> selects exactly FILE and
is an error when it cannot be read. These options are mutually exclusive.

Without either option, select the first readable regular file in this order:

=over 4

=item 1.

The nearest C<.mdtidyrc> found by walking from the initial working directory
to the filesystem root.

=item 2.

C<MDTIDY>, interpreted as a profile filename. If it names a directory, append
C<.mdtidyrc>. A defined but unreadable value is an error; it does not fall
through to later locations.

=item 3.

C<.mdtidyrc> in the user's home directory.

=item 4.

C</usr/local/etc/mdtidyrc>, then C</etc/mdtidyrc> on Unix-like systems.

=back

Select one profile; do not merge discovered profiles. Discovery uses the
process's initial working directory, independent of input paths, so one
multi-file invocation has one configuration. The library does not inspect
profiles unless its caller requests resolution through this class.

=head1 PROFILE GRAMMAR

Profiles are strict UTF-8 text. Blank lines are ignored. An unquoted C<#>
starts a comment. Single and double quotes group a value and are removed;
backslash escapes the next character. A physical line contains one or more
complete long options separated by horizontal whitespace. Line continuation,
short options, environment expansion, interpolation, include files, and named
option aliases are unsupported.

Each token is either C<--name=value> or C<--name value>. Boolean options also
accept C<--name> and C<--no-name>. Option and rule IDs are ASCII
case-insensitive; diagnostic output uses their canonical spelling. Underscores
and hyphens are not interchangeable.

Only configuration options are valid in profiles. In particular, C<--help>,
C<--output>, C<--inplace>, C<--profile>, C<--noprofile>, input paths, and dump
operations are errors in a profile.

Example:

    --config-version=1
    --all=error
    --MD009=fix
    --MD013=warn --MD013-line-length=100
    --MD040=off

=head1 PRECEDENCE

Resolution applies these layers in order:

=over 4

=item 1.

Built-in defaults.

=item 2.

The selected profile, when any.

=item 3.

Configuration options from the command line or the library caller.

=back

Within the profile and explicit-option layers, process options from left to
right. C<--all=POLICY> assigns that policy to every discovered rule at that
point; later per-rule assignments can override it. A later C<--all> replaces
earlier per-rule assignments in the same layer. Rule parameters are independent
of policy and remain configured while a rule is C<off>.

=head1 CONFIGURATION VERSION

C<--config-version=1> selects the grammar and defaults described here. Version
1 is the default when the option is omitted. Reject unsupported versions before
processing documents. Teams should state the version in shared profiles.

=head1 RULE SELECTION AND FIX POLICY

C<--all=POLICY> sets all discovered rules. C<--MDXXX=POLICY> sets one rule by
its canonical ID. POLICY is exactly one of C<off>, C<warn>, C<error>, or
C<fix>. Rule aliases and tags do not select rules.

C<off> disables checking and correction. C<warn> and C<error> report without
editing. C<fix> reports during C<check> and permits supported corrections
during C<tidy>. A remaining C<fix> violation has error severity. If a fixer
cannot produce a justified edit, retain the violation and explain why automated
fixing is unavailable.

MD302 is an exception to ordinary disabling: C<off> suppresses its diagnostic
but cannot permit analysis of invalid UTF-8. All four policies stop the document
on invalid bytes with an incomplete Result and no write. See
L<Markdown::Tidy::Rule::MD302>.

MD009, MD012, MD013, MD019, MD021, MD029, MD047, and the project-specific MD301
default to C<fix>.
All other rules from MD001 through MD047, including MD040 and MD041, default to C<error>.
Project-specific MD302 and MD303 default to C<error>.
MD303 skips its check when the Markdown source directory is unknown; this is
source context, not a configurable base-directory fallback.
MD304 defaults to C<off>. Enable it explicitly to require YAML front matter;
its C<schema=skill> parameter adds skill-metadata constraints. It has no fixer.
MD305 defaults to C<off>; enabling it selects the project heading-ID convention
in L<Markdown::Tidy::Rule::MD305>, not arbitrary renderer compatibility. It has
no parameters or automatic fix. It checks same-document fragments without a
source pathname, but skips cross-file links when the source directory is unknown.
MD306 and MD307 default to C<off>. MD306 validates selected JSON/YAML fences
without edits. MD307 formats selected JSON fences only after validating them;
it validates even when MD306 is C<off>. Each rule has its own C<languages>
parameter, independent of policy and of the other rule's language selection.
During C<tidy>, rules with a C<fix> policy apply supported corrections, while
violations needing judgment remain for a person or agent to address. A C<fix> rule must decline
an edit when its context is uncertain and report why it cannot correct the
violation. A default C<fix> policy cannot edit during C<check> or write a file
without an explicit destination or CLI output option.

=head1 GLOBAL DEFAULTS

=over 4

=item config-version

Integer; default 1. The only accepted value in this version is 1.

=item max-attempts

Integer; fixed at 10 and not configurable. This includes the
initial correction traversal and all C<rerun-self> and C<re-run> attempts.

=item protect-start, protect-end

Literal strings; defaults C<< <!-- prettier-ignore-start --> >> and
C<< <!-- prettier-ignore-end --> >>. Accept C<--protect-start=STRING> and
C<--protect-end=STRING> in argv and profiles. Quote marker values containing
spaces in profiles. Reject empty, equal, multiline or NUL-containing values,
and values with surrounding ASCII spaces/tabs. Effective values appear in
C<--dump-config>. See L<Markdown::Tidy/PROTECTED REGIONS> for matching and
preservation semantics. MD308 controls malformed-marker diagnostics only.

=back

=head1 RULE PARAMETER DEFAULTS

Use C<--MDXXX-PARAMETER=VALUE> to override a rule parameter. Parameters absent
from this list are errors. Rules not listed have no parameters.

=over 4

=item MD001

C<front-matter-title> is C<^\s*title\s*[:=]>.

=item MD002

C<level> is 1 and accepts integers from 1 through 6.
C<front-matter-title> is C<^\s*title\s*[:=]>.

=item MD003

C<style> is C<consistent>; accepted values are C<consistent>, C<atx>,
C<atx-closed>, C<setext>, and C<setext-with-atx>.

=item MD004

C<style> is C<consistent>; accepted values are C<consistent>, C<asterisk>,
C<plus>, C<dash>, and C<sublist>.

=item MD007

C<indent> is 3 and accepts positive integers.

=item MD009

C<br-spaces> is 0 and accepts nonnegative integers. Outside fenced payloads,
this removes even two-space hard breaks by default.
Values 0 and 1 disable the hard-break exception; values of 2 or more permit
exactly that many trailing ASCII spaces with no tabs in the suffix. MD009 also
reports trailing ASCII tabs in code and front matter. Correction preserves
fenced payloads and removes non-exempt suffixes elsewhere; interior tabs remain
MD010's concern.

=item MD010

C<ignore-code-blocks> is false.

=item MD013

C<line-length> is 80 and accepts positive integers. C<ignore-code-blocks> is
false, C<code-blocks> is true,
C<tables> is true, C<headings> is true, and C<treat-links-as-single-words> is
false. C<code-blocks> is deprecated;
code is ignored when C<ignore-code-blocks> is true or C<code-blocks> is false.
Explicit C<code-blocks=false> produces a deprecation warning.
C<reflow-list-items> is true: join soft lines within overlong items before
wrapping. Set it to false to wrap long list lines independently. New continuation
lines use existing item indentation, then the indentation its siblings agree on,
falling back to the column where the item's text starts.

=item MD024

C<allow-different-nesting> is false.

=item MD025

C<level> is 1 and accepts integers from 1 through 6.
C<front-matter-title> is C<^\s*title\s*[:=]>.

=item MD026

C<punctuation> is C<.,;:!?>. The value is a possibly empty string of literal
Unicode characters, not regular-expression syntax.

=item MD029

C<style> is C<one>; the other accepted value is C<ordered>.

=item MD030

C<ul-single>, C<ol-single>, C<ul-multi>, and C<ol-multi> are all 1 and accept
positive integers.

=item MD033

C<allowed-elements> is the empty list. Its value is a comma-separated list of
ASCII HTML element names; surrounding ASCII whitespace is ignored and names
are canonicalized to lowercase. Empty entries and invalid names are errors.

=item MD034

C<allow-quoted> is false.

=item MD035

C<style> is C<consistent>. Any other nonempty value is the exact horizontal
rule spelling required by the rule and must itself be recognized as a
standalone CommonMark 0.31.2 thematic-break line. Reject multiline values and
container prefixes. L<Markdown::Tidy::Rule::MD035> defines the exact marker and
whitespace syntax and contextual source exclusions.

=item MD036

C<punctuation> is C<.,;:!?>. The value is a possibly empty string of literal
Unicode characters, not regular-expression syntax.

=item MD041

C<level> is 1 and accepts integers from 1 through 6.
C<front-matter-title> is C<^\s*title\s*[:=]>.

=item MD046

C<style> is C<fenced>; accepted values are C<fenced>, C<indented>, and
C<consistent>.

=item MD304 (project-specific)

C<schema> is C<yaml>; accepted values are C<yaml> and C<skill>. Both require
safe YAML front-matter validation when MD304 is enabled. C<skill> additionally
checks name/description constraints and the source-directory basename. Unknown
source directory produces a diagnostic for the unavailable name comparison.
See L<Markdown::Tidy::Rule::MD304> for the complete contract.

=item MD306 (project-specific)

C<languages> defaults to C<json,yaml>. It is a comma-separated set in the
canonical order C<json,yaml>; C<yaml> also recognizes C<yml> fence labels.
An empty value selects none. Reject unknown or repeated names, including
C<yml> as a configuration value. See L<Markdown::Tidy::Rule::MD306>.

=item MD307 (project-specific)

C<languages> defaults to C<json>. The only nonempty value is
C<json>; an empty value selects none. C<yaml>, C<yml>, and C<perl> are invalid
values. See
L<Markdown::Tidy::Rule::MD307>.

=back

Boolean values are exactly C<true> or C<false>. Integer values are unsigned
ASCII decimal integers within the ranges stated above. Enum values use the
lowercase, hyphenated spellings shown above. Other string values preserve
decoded profile content.

C<front-matter-title> is either C<none> or a Perl-compatible pattern string
without delimiters. It is compiled without implicit flags. Reject code
assertions and dynamic regular-expression constructs. Invalid patterns are
configuration errors.

=head1 VALIDATION AND INSPECTION

Load the rule catalog before validating rule options. Reject unknown options,
rule IDs, policies, parameters, enum values, booleans, integers, patterns, and
duplicate rule IDs or aliases. Validate the complete effective configuration
before reading document content or opening any destination.

C<resolve> validates policies and schemas without invoking rule behavior.
Before document I/O, the engine separately checks implementation availability
for enabled rules and for MD302 even under C<off>. See
L<Markdown::Tidy::Rules/IMPLEMENTATION AVAILABILITY>.

C<--dump-profile> prints the selected profile path and decoded contents, or
states that no profile was selected, then exits 0. C<--dump-config> prints the
canonical effective configuration after all overrides, then exits 0.
C<--list-rules> prints canonical IDs, policy, aliases, and descriptions in
execution order, then exits 0. These inspection options are CLI-only and
mutually exclusive with document inputs and output modes.

=head1 LIBRARY METHODS

These methods resolve configuration without invoking rule behavior.

=head2 resolve

Resolve and validate the constructor's explicit options and selected profile,
cache the immutable effective values, and return this Config object. Repeated
calls reuse the resolved configuration rather than rereading profiles. Do not
consume the caller's C<@ARGV>. C<Markdown::Tidy-E<gt>new(config =E<gt> $config)>
accepts the returned object and validates it before document I/O.

=head2 policy_for($rule_id)

Return the effective C<off>, C<warn>, C<error>, or C<fix> policy for a canonical
rule ID, resolving first if needed. Unknown IDs are configuration errors.

=head2 params_for($rule_id)

Return a defensive hash reference of validated effective parameters, keyed by
their canonical lowercase, hyphenated names. Return an empty hash for a rule
without parameters. Resolve first if needed; callers cannot alter the cached
configuration by modifying this returned hash.

=head2 global($name), as_hash, warnings

Return one global value, a defensive projection of globals and rule settings,
or a defensive array of configuration warnings. These resolve first if needed.

=head2 profile_path, profile_content

Return the selected absolute profile path and decoded content, or undef when
no profile was selected. Resolution caches both with the effective values.

=head2 profile_tokens($text, $source)

Tokenize decoded profile text into token/source pairs, retaining physical-line
boundaries and source labels. This class method supports fixture validation.

=head2 Internal resolution helpers

C<_is_boolean_option($name)> consults the shared global and rule-parameter
schemas without resolving profiles. Both profile parsing and the command
parser use it for boolean spelling and value handling.

C<_read_profile($path)> reads a strict UTF-8 regular file.
C<_apply_options($tokens, $values, $selection, $profile)> applies validated
options to working values; profile mode rejects selection and CLI controls.
Constructor C<BUILDARGS> captures the initial working directory and copies argv.

=head1 ERRORS

Configuration and profile errors include the source filename and line number
when available. Use ordinary C<Carp::croak> exceptions. The CLI catches these
configuration failures and maps them to exit status 2 before document input
or destination output. Document validation findings are separate Result outcomes.

=head1 SEE ALSO

L<Markdown::Tidy>, L<Markdown::Tidy::Rules>

=cut
