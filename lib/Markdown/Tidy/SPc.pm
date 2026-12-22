package Markdown::Tidy::SPc;

use strict;
use warnings;

use File::Spec;
use Sys::Path; # remove after install

sub _path_types { qw(prefix docdir) }

sub prefix { Sys::Path->find_distribution_root(__PACKAGE__) }
sub docdir { File::Spec->catdir(__PACKAGE__->prefix, 'docs') }

1;

__END__

=head1 NAME

Markdown::Tidy::SPc - documentation paths for Markdown-Tidy

=head1 SYNOPSIS

    use File::Spec;
    use Markdown::Tidy::SPc;

    my $skill = File::Spec->catfile(
        Markdown::Tidy::SPc->docdir, qw(mdtidy skills mdtidy SKILL.md),
    );

=head1 METHODS

=head2 prefix

The checkout root during development and the Sys::Path prefix after install.

=head2 docdir

The parent directory of the F<mdtidy/> documentation tree. In a checkout
this is F<docs/>. The installer replaces the accessor with the documentation
path configured by L<Sys::Path>.

=cut
