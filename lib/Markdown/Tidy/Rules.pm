package Markdown::Tidy::Rules;
use Moose;
use namespace::autoclean;
use Module::Loader 0.05;
use Markdown::Tidy::Rule;
use Markdown::Tidy::Util::Schema;
use Carp         qw(croak);
use Scalar::Util qw(blessed);

has loader => (is => 'ro', default => sub {Module::Loader->new});
has _catalog => (is => 'ro', isa => 'HashRef', lazy => 1, builder => '_build_catalog');

sub _build_catalog {
    my ($self) = @_;
    my @names = sort grep {/\AMarkdown::Tidy::Rule::MD[0-9]{3}\z/}
        $self->loader->find_modules('Markdown::Tidy::Rule');
    croak 'No discovered rules' unless @names;
    my (%catalog, %aliases);
    for my $name (@names) {
        $self->loader->load($name);
        croak "Invalid rule class $name" unless $name->isa('Markdown::Tidy::Rule');
        my $rule = $name->new;
        my $m    = $rule->metadata;
        croak "Invalid metadata for $name"
            unless ref($m) eq 'HASH'
            && defined($m->{id})
            && $m->{id} =~ /\AMD[0-9]{3}\z/
            && defined($m->{description})
            && !ref($m->{description})
            && length($m->{description})
            && defined($m->{implementation_status})
            && $m->{implementation_status} =~ /\A(?:pending|ready)\z/
            && defined($m->{default_policy})
            && $m->{default_policy} =~ /\A(?:off|warn|error|fix)\z/
            && ref($m->{aliases}) eq 'ARRAY'
            && ref($m->{tags}) eq 'ARRAY'
            && ref($m->{parameters}) eq 'HASH';
        croak "Duplicate rule $m->{id}" if exists $catalog{$m->{id}};
        croak "Invalid canonical ID for $name" unless $name eq 'Markdown::Tidy::Rule::' . $m->{id};
        for my $alias (@{$m->{aliases}}) {
            croak "Invalid alias for $name"
                unless defined($alias) && !ref($alias) && $alias =~ /\A[a-z][a-z0-9-]*\z/;
            croak "Duplicate alias $alias" if $aliases{$alias}++;
        }
        for my $tag (@{$m->{tags}}) {
            croak "Invalid tag for $name"
                unless defined($tag) && !ref($tag) && $tag =~ /\A[a-z][a-z0-9_-]*\z/;
        }
        for my $param (keys %{$m->{parameters}}) {
            my $s = $m->{parameters}{$param};
            croak "Invalid parameter schema $name/$param"
                unless $param =~ /\A[a-z][a-z0-9-]*\z/
                && ref($s) eq 'HASH'
                && exists($s->{default})
                && defined($s->{type})
                && $s->{type} =~
                /\A(?:boolean|integer|enum|string|pattern|elements|thematic-break|languages)\z/;
            croak "Invalid enum schema $name/$param"
                if $s->{type} =~ /\A(?:enum|languages)\z/
                && (ref($s->{values}) ne 'ARRAY' || !@{$s->{values}});
            Markdown::Tidy::Util::Schema::validate($s, $s->{default}, "$name/$param metadata", 1);
        }
        if ($m->{implementation_status} eq 'ready') {
            for my $method (qw(check tidy)) {
                croak "Ready rule $name uses placeholder $method"
                    if $rule->can($method) == Markdown::Tidy::Rule->can($method);
            }
        }
        $catalog{$m->{id}} = $rule;
    }
    return \%catalog;
}
sub catalog {+{%{$_[0]->_catalog}}}

sub ordered {
    my ($self) = @_;
    return [sort {$a->prio <=> $b->prio || $a->id cmp $b->id} values %{$self->_catalog}];
}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rules - lazy rule metadata catalog and shared rule contract

=head1 SYNOPSIS

    my $registry = Markdown::Tidy::Rules->new;
    my $rules = $registry->catalog;
    my $check_result = $rules->{'MD001'}->check(
        document => $document,
        params   => $params,
    );

    my $tidy_result = $rules->{'MD001'}->tidy(
        document => $document,
        params   => $params,
    );

These are engine-owned invocations. Before a fix-rule C<tidy> call, the engine
establishes the active authorization context on Document. A standalone rule
call does not by itself authorize source edits.

=head1 METHODS

=head2 catalog

Return a hash reference of all rules, keyed by canonical rule ID such as
C<MD001>, with rule objects as values. The hash is a new copy on each call, so
changing it does not affect the registry. The rule objects are shared. The first
call discovers and loads the rules and croaks if one is invalid; see
L</DISCOVERY>.

=head2 ordered

Return a new array reference of the same rule objects in the order the engine
runs them; see L</EXECUTION ORDER>. It loads the catalog if needed.

=head1 DISCOVERY

The registry discovers and loads classes in
C<Markdown::Tidy::Rule> through L<Module::Loader> when first needed and retains
its catalog for subsequent access. Constructing the registry alone does not
perform discovery. Load failures and invalid or duplicate metadata are errors,
not reasons to silently omit a rule. Discovery uses:

    my $loader = Module::Loader->new;
    my @names = $loader->find_modules('Markdown::Tidy::Rule');

Before loading, retain only direct names matching
C<Markdown::Tidy::Rule::MD> followed by exactly three ASCII digits. Ignore
nested namespaces, helpers, and the parent. Sort names before calling
C<$loader-E<gt>load($name)>; discovery order is not execution order.
Discovery does not establish a public plugin API. The namespace argument has
no literal C<::*> suffix.

=head1 IMPLEMENTATION AVAILABILITY

Each rule declares C<pending> or C<ready> under the
L<Markdown::Tidy::Rule/implementation_status> contract. The registry validates
metadata and requires C<ready> classes to override the parent's throwing
C<check> and C<tidy> placeholders. Load failures, missing metadata, and invalid
status values are errors.

Before document I/O, the engine requires MD302 to be ready regardless of policy
and every other enabled rule to be ready. An enabled pending rule is an
operational usage/configuration error, not a Markdown diagnostic or a successful
skip. Inspection and configuration resolution can use metadata without invoking
rule behavior. The runtime catalog has no separate hard-coded list of IDs.

=head1 EXECUTION ORDER

Rules are ordered by ascending numeric C<prio>, then by canonical rule ID.
Concrete rules inherit the default priority of 100 from L<Markdown::Tidy::Rule>;
subclasses may override it. Duplicate IDs are errors, so the ID provides a
unique tie-breaker. Discovery order and hash iteration order do not determine
execution order. The parent class itself is excluded from the catalog.

Check-only operations examine one unchanged document. Tidying invokes C<tidy> for
C<fix> rules and C<check> for C<warn> and C<error> rules against the current
source; C<off> rules are skipped. Fix rules apply individual edits through
C<$document-E<gt>apply_edit($edit)> and obtain refreshed views before their next
edit. A tidy result can request
C<continue>, C<rerun-self>, or C<re-run>; see L<Markdown::Tidy::Rule>.

MD302 is a byte-level preflight before Base, not an ordinary scheduled rule.
Its precedence is stronger than any numeric C<prio>: if invalid UTF-8 is
found, stop before any other rule or edit regardless of its policy. A
suppressed or warning-level finding still makes analysis incomplete, not valid.

The engine performs a read-only post-check of all enabled rules on the current
snapshot after reaching the end of the list or receiving a restart request.
If no actionable C<fix> findings remain, correction stops, even when C<error> findings
leave the result invalid. Otherwise the next attempt uses the requested restart
location, or the beginning after reaching the end of the list. Stop if a
traversal leaves bytes unchanged, including edits that undo each other within
that traversal. Ignore restart requests from invocations that do not change
bytes and proceed to later rules. Informational findings never force retries.
Original diagnostics come from a separate unchanged input snapshot.

The retry limit is 10. Use one shared budget of 10
correction attempts, including the initial traversal. Each C<rerun-self>,
C<re-run>, or retry after an end-of-list post-check with C<fix> findings consumes the next
attempt. C<continue> stays within the current attempt. A self-retry starts at
the current rule rather than at the beginning. This bounds local retry loops
as well as full restarts; it does not permit ten additional retries per rule.

The post-check after attempt 10 always runs. If actionable C<fix> findings
remain and the traversal changed bytes, the
engine stops without an eleventh attempt and returns an invalid Result with
remaining violations and
exhaustion metadata. This is not an operational exception. Oscillation across
byte-changing traversals uses this budget; there is no separate early cycle
detector or rollback on repeated states. Read-only post-checks do not consume correction attempts
or obey rule restart directives.

Scheduling order does not guarantee that one pass is sufficient.

The per-rule POD describes behavior, aliases, tags, parameters, and correction
limits. L<Markdown::Tidy::Config> documents parameter defaults and rule policies.

=head1 RULE CONTRACT

Metadata identifies the rule, aliases, tags, parameter schemas/defaults,
required document views, and correction capability. Unknown IDs or parameters
must not be silently ignored. Rules receive shared document views and validated
parameters. They do not read profiles, print reports, or write files.

Decoded-document rules expose C<check(document =E<gt> $document, params =E<gt>
$params)> and C<tidy(document =E<gt> $document, params =E<gt> $params)>.
MD302 instead receives the raw byte snapshot before a Document exists.
Its C<check>/C<tidy> return the two-field C<valid_utf8>/C<byte_offset> gate
payload defined in L<Markdown::Tidy::Rule::MD302>, not the ordinary returns
below. The engine constructs the public complete or incomplete Result.
C<check> is read-only. C<tidy> may apply permitted source changes only through
the controlled Document method; neither method writes external output.
C<tidy> does not require a prior C<check> call or cached check results.

C<check> returns an array reference of diagnostics. C<tidy> applies edits as it
goes and returns a hash reference with C<diagnostics> (an array reference) and
C<action> (C<continue>, C<rerun-self>, or C<re-run>; omitted means C<continue>).
It does not return pending edit proposals. Unknown actions are contract errors.
Diagnostic projections use the fields documented in the fixture guide. Their
locations describe the snapshot checked; a rule that edits must refresh its
views before returning current-revision diagnostics. The separate pre-tidy check
preserves original findings with C<not-requested> correction status. Do not
retroactively annotate or historically match those findings to edits; applied
changes belong in the flat history. Final fix findings with a known current
unavailable reason use C<unavailable>; otherwise residual fix findings at the
limit use C<exhausted>. Each applied Edit identifies its before-revision
and byte range. Unavailable corrections include an explanation.

Informational findings preserve their configured policy and add
C<informational: true> to the diagnostic projection. They explain retained
constructs, have C<not-requested> correction status, and do not affect validity,
warning status, or retries. Ordinary findings omit that optional member.

CLI report-only assessment may call an optional non-mutating
C<assess(document =E<gt> $document, params =E<gt> $params, config =E<gt> $config)>
method returning C<{ diagnostics =E<gt> [...] }>. Locations and reasons must
describe the original snapshot before any edits. MD009, MD013, MD029 and MD307 provide this
method because one invocation can mix safe corrections and unavailable fixes.
Otherwise the CLI assesses C<tidy> on a private original-snapshot copy and
accepts reasons only if that copy's revision stays zero. Assessment never
changes public API check diagnostics or contributes correction attempts.

The engine controls edit authorization for the active C<fix> rule and records
each application in the flat history. Report invalid rule contracts or edits
with C<Carp::croak>, including rule/revision/range context where applicable.

The engine applies off/warn/error/fix policies. Check-only runs and post-checks call only
C<check>, including for rules configured as C<fix>. The tidy operation only
permits edits from fix rules, including in-memory tidying without a destination.
The engine reports violations for which automated fixing
is unavailable and preserves their affected source. See L<Markdown::Tidy>.

=head1 CATALOG

=over 4

=item MD001

L<Markdown::Tidy::Rule::MD001>

=item MD002

L<Markdown::Tidy::Rule::MD002>

=item MD003

L<Markdown::Tidy::Rule::MD003>

=item MD004

L<Markdown::Tidy::Rule::MD004>

=item MD005

L<Markdown::Tidy::Rule::MD005>

=item MD006

L<Markdown::Tidy::Rule::MD006>

=item MD007

L<Markdown::Tidy::Rule::MD007>

=item MD009

L<Markdown::Tidy::Rule::MD009>

=item MD010

L<Markdown::Tidy::Rule::MD010>

=item MD011

L<Markdown::Tidy::Rule::MD011>

=item MD012

L<Markdown::Tidy::Rule::MD012>

=item MD013

L<Markdown::Tidy::Rule::MD013>

=item MD014

L<Markdown::Tidy::Rule::MD014>

=item MD018

L<Markdown::Tidy::Rule::MD018>

=item MD019

L<Markdown::Tidy::Rule::MD019>

=item MD020

L<Markdown::Tidy::Rule::MD020>

=item MD021

L<Markdown::Tidy::Rule::MD021>

=item MD022

L<Markdown::Tidy::Rule::MD022>

=item MD023

L<Markdown::Tidy::Rule::MD023>

=item MD024

L<Markdown::Tidy::Rule::MD024>

=item MD025

L<Markdown::Tidy::Rule::MD025>

=item MD026

L<Markdown::Tidy::Rule::MD026>

=item MD027

L<Markdown::Tidy::Rule::MD027>

=item MD028

L<Markdown::Tidy::Rule::MD028>

=item MD029

L<Markdown::Tidy::Rule::MD029>

=item MD030

L<Markdown::Tidy::Rule::MD030>

=item MD031

L<Markdown::Tidy::Rule::MD031>

=item MD032

L<Markdown::Tidy::Rule::MD032>

=item MD033

L<Markdown::Tidy::Rule::MD033>

=item MD034

L<Markdown::Tidy::Rule::MD034>

=item MD035

L<Markdown::Tidy::Rule::MD035>

=item MD036

L<Markdown::Tidy::Rule::MD036>

=item MD037

L<Markdown::Tidy::Rule::MD037>

=item MD038

L<Markdown::Tidy::Rule::MD038>

=item MD039

L<Markdown::Tidy::Rule::MD039>

=item MD040

L<Markdown::Tidy::Rule::MD040>

=item MD041

L<Markdown::Tidy::Rule::MD041>

=item MD046

L<Markdown::Tidy::Rule::MD046>

=item MD047

L<Markdown::Tidy::Rule::MD047>

=item MD301 (project-specific)

L<Markdown::Tidy::Rule::MD301>

=item MD302 (project-specific)

L<Markdown::Tidy::Rule::MD302>

=item MD303 (project-specific)

L<Markdown::Tidy::Rule::MD303>

=item MD304 (project-specific)

L<Markdown::Tidy::Rule::MD304>

=item MD305 (project-specific)

L<Markdown::Tidy::Rule::MD305>

=item MD306 (project-specific)

L<Markdown::Tidy::Rule::MD306>

=item MD307 (project-specific)

L<Markdown::Tidy::Rule::MD307>

=item MD308 (project-specific)

L<Markdown::Tidy::Rule::MD308>

=back

=head1 SEE ALSO

The internal C<_build_catalog> builder discovers, loads and validates all
direct candidate names before caching the catalog. Invalid metadata, including
parameter defaults and ready placeholders, is fatal.

L<Markdown::Tidy>, L<Markdown::Tidy::Config>, L<Markdown::Tidy::Document>,
L<Markdown::Tidy::Edits>

=cut
