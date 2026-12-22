package Markdown::Tidy::Util::Bytes;
use strict;
use warnings;
use Carp   qw(croak);
use Encode qw(decode FB_CROAK);

sub valid_bytes {
    my ($bytes) = @_;
    croak 'Expected raw UTF-8 byte string'
        if !defined($bytes) || ref($bytes) || utf8::is_utf8($bytes);
    eval {decode('UTF-8', $bytes, FB_CROAK)};
    croak "Invalid UTF-8 bytes: $@" if $@;
    return 1;
}
sub lines {[$_[0] =~ /[^\r\n]*(?:\r\n|\r|\n)|[^\r\n]+\z/g]}

sub boundary {
    my ($bytes, $offset) = @_;
    return 0 unless defined($offset) && $offset =~ /\A[0-9]+\z/ && $offset <= length($bytes);
    return 1 if $offset == length($bytes);
    return (ord(substr($bytes, $offset, 1)) & 0xc0) != 0x80;
}
1;

=head1 NAME

Markdown::Tidy::Util::Bytes - raw UTF-8 and physical-line primitives

=head1 FUNCTIONS

=head2 valid_bytes($bytes)

Require an unflagged scalar containing valid UTF-8 bytes; throw on invalid input.
This defensive infrastructure check does not replace the MD302 operation gate.

=head2 lines($bytes)

Return raw physical-line strings retaining CRLF, CR, LF or missing final EOL.
Empty input has no lines; a final terminator does not create a synthetic line.

=head2 boundary($bytes, $offset)

Return whether a zero-based offset lies at a code-point boundary, including EOF.
The byte string must already be valid UTF-8.

=cut
