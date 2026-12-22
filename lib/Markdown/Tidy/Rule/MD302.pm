package Markdown::Tidy::Rule::MD302;
use Moose;
use namespace::autoclean;
extends 'Markdown::Tidy::Rule';

sub metadata {
    return {
        id                    => 'MD302',
        description           => 'Invalid UTF-8 input',
        implementation_status => 'ready',
        default_policy        => 'error',
        aliases               => [],
        tags                  => ['project-specific'],
        parameters            => {},
    };
}

sub check {
    my ($self, %args) = @_;
    my $bytes = ${$args{source_bytes}};
    $bytes =~ /\A((?:
        [\x00-\x7f] |
        [\xc2-\xdf][\x80-\xbf] |
        \xe0[\xa0-\xbf][\x80-\xbf] |
        [\xe1-\xec\xee-\xef][\x80-\xbf]{2} |
        \xed[\x80-\x9f][\x80-\xbf] |
        \xf0[\x90-\xbf][\x80-\xbf]{2} |
        [\xf1-\xf3][\x80-\xbf]{3} |
        \xf4[\x80-\x8f][\x80-\xbf]{2}
    )*)/x;
    my $offset = length($1);
    return {
        valid_utf8  => $offset == length($bytes) ? 1     : 0,
        byte_offset => $offset == length($bytes) ? undef : $offset
    };
}
sub tidy {shift->check(@_)}
__PACKAGE__->meta->make_immutable;
1;

=encoding utf-8

=head1 NAME

Markdown::Tidy::Rule::MD302 - Invalid UTF-8 input

=head1 DESCRIPTION

Validate the complete raw source snapshot as UTF-8 before Document decodes
characters or Base analyzes blocks. MD302 is the first preflight step, not a
normal character-based rule scheduled by numeric priority. Report the first
invalid byte sequence and its zero-based byte offset; do not invent a character
column for bytes that cannot be decoded. The original bytes remain unchanged.

Any invalid sequence ends analysis for that document before other rules run.
The result is incomplete and never valid, regardless of policy. An C<off>
policy suppresses the MD302 diagnostic; C<warn> and C<error> report at their
respective severities. The default is C<error>. C<fix> reports the error and
explains that automatic repair is unavailable: a person must choose the
intended encoding or replacement text. No policy permits writing incomplete
output; the CLI returns status 3, including for C<off> and C<warn>.

Valid UTF-8 produces no diagnostic. A Perl character string supplied by the
caller is encoded to UTF-8 before this gate; only raw byte inputs can contain
invalid UTF-8. An I/O failure is an operational error, not an MD302 violation.

=head1 METHODS

=head2 check(source_bytes => \$bytes, params => $params)

The engine calls the byte-level check on the raw snapshot before constructing
a decoded Document. This is the one exception to the decoded-document rule
signature; C<source_bytes> is a reference to the immutable raw snapshot.
Return a hash reference with exactly C<valid_utf8> and C<byte_offset>. For valid
bytes, return true and C<undef> offset; for invalid bytes, return false and the
first invalid sequence's zero-based offset. This gate return is not a public
Result or a diagnostic array, and never depends on the configured policy.

The engine owns Result construction. On false C<valid_utf8>, it stops before
Document/Base, returns original raw bytes with C<incomplete> true, C<is_valid>
false, zero attempts, and empty history/diff, and writes nothing. Under C<off>
it emits no diagnostic; C<warn>/C<error> select the corresponding severity;
C<fix> emits an error with the unavailable-repair explanation. In every case
the CLI returns status 3. Diagnostic absence is never proof of valid bytes.
On true C<valid_utf8>, the engine continues normal Document processing.

=head2 tidy(source_bytes => \$bytes, params => $params)

Return the same two-field gate payload as C<check>, never edits or a scheduler
action. The engine uses the operation and policy to construct original and
final diagnostics: pre-tidy findings remain C<not-requested>, while a final
C<fix> finding reports unavailable repair. MD302 is excluded from the ordinary
decoded-document check-array/tidy-hash return contract.

=head1 SEE ALSO

L<Markdown::Tidy::Document>, L<Markdown::Tidy::Role::Base>,
L<Markdown::Tidy::Result>

=cut
