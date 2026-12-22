package Markdown::Tidy::Rule;
use Moose;
use namespace::autoclean;
use Carp     qw(croak);
use Storable qw(dclone);

has prio => (is => 'ro', isa => 'Int', default => 100);
sub metadata              {croak 'Concrete rule metadata required'}
sub id                    {$_[0]->metadata->{id}}
sub description           {$_[0]->metadata->{description}}
sub implementation_status {$_[0]->metadata->{implementation_status}}
sub default_policy        {$_[0]->metadata->{default_policy}}
sub aliases               {dclone($_[0]->metadata->{aliases})}
sub tags                  {dclone($_[0]->metadata->{tags})}
sub parameter_schema      {dclone($_[0]->metadata->{parameters})}
sub check                 {croak $_[0]->id . ': pending rule behavior'}
sub tidy                  {croak $_[0]->id . ': pending rule behavior'}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule - metadata parent class for Markdown rules

=head1 DESCRIPTION

This class provides the shared contract for concrete
C<Markdown::Tidy::Rule::MDXXX> classes. It is not an executable catalog rule. Concrete rules supply
their identity, metadata, checking behavior, and optional corrections.

=head1 METHODS

=head2 metadata, id, description, default_policy, aliases, tags, parameter_schema

Concrete C<metadata> methods supply canonical identity, description, policy,
implementation status, aliases, tags and parameter schemas. The parent exposes
these through accessors; array and schema accessors return defensive copies.
The registry validates metadata before making a catalog available.

=head2 implementation_status

Read-only metadata value C<pending> or C<ready>, supplied by each concrete
rule. The registry requires C<ready> rules to override both C<check> and
C<tidy>; the parent's placeholders throw an exception. The engine rejects
enabled C<pending> rules before document I/O and requires MD302 to be C<ready>
regardless of policy. Implementation status is separate from rule policy.

A check-only rule still supplies a tidy method that explains unavailable
fixes. MD302 supplies its separate byte-gate methods.

=head2 prio

Read-only integer priority, defaulting to 100. Lower values run first.
Subclasses may supply a different default. Rules with equal priorities run
in lexical order of their unique canonical rule ID, such as C<MD001>, not
their description or alias. Priority is rule metadata, not a user style
parameter.

=head2 check(document => $document, params => $params)

Concrete instances analyze the supplied document and return diagnostics as
described in L<Markdown::Tidy::Rules>. Checks do not propose edits, mutate the
document, or write output.

=head2 tidy(document => $document, params => $params)

Every decoded-document rule exposes this method, including rules without automatic
corrections. Apply each supported correction immediately through
C<$document-E<gt>apply_edit($edit)> using a L<Markdown::Tidy::Edit> object
against the current document revision. Return a hash reference with
C<diagnostics> (an array reference) and C<action> (a scheduler action, default
C<continue>). A prior C<check> call is not required. For violations without safe
corrections, retain the source and return an explanatory diagnostic.

The engine invokes C<tidy> only for rules configured as C<fix> during a tidy
operation. Rules must not bypass the document's controlled application method
or write external output. That method validates and records each edit, advances
the revision when bytes change, and refreshes source views. Reacquire blocks
and coordinates before the next edit; cached spans identify older snapshots.
The document rejects edits outside the authorized active fix-rule context.
See L<Markdown::Tidy::Rules> for the shared result contract.
MD302 is a byte-level preflight exception: it receives raw bytes before a
Document can be constructed and never proposes a replacement for invalid bytes.
Its gate methods return C<valid_utf8> and C<byte_offset> as described in
L<Markdown::Tidy::Rule::MD302>; the engine constructs the incomplete Result.

=head1 SCHEDULER ACTIONS

A rule tidy result may request one of these actions after its immediate edits.
C<continue> is the default.

=over 4

=item continue

Proceed to the next rule in priority/ID order.

=item rerun-self

Request another invocation of this rule against the updated document, followed
by the remaining rules if it continues.

=item re-run

Request a restart at the beginning of the ordered rule list.

=back

These are result values, not Perl loop-control statements. The engine owns
control flow, post-checks, and retry limits. Check-only invocations and
post-checks do not apply edits or act on restart requests. See
L<Markdown::Tidy::Rules> for the counting contract.
Ignore a restart request when that invocation leaves bytes unchanged, so later
rules can still apply corrections in the current traversal.

=head1 ORDERING LIMITS

A fixed priority and ID order makes rule scheduling deterministic. It does
not guarantee compatible corrections or convergence. A later rule can expose
a violation handled by an earlier rule, requiring another pass. Rules may
alternate without convergence; the shared ten-attempt budget bounds restarts.
There is no separate cycle detector or cycle-specific rollback.

=head1 SEE ALSO

L<Markdown::Tidy::Rules>, L<Markdown::Tidy::Edits>

=cut
