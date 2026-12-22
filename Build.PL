use strict;
use warnings;
use Module::Build 0.4004;
use Module::Build::SysPath 0.20;

my $builder = Module::Build::SysPath->new(
    module_name          => 'Markdown::Tidy',
    dist_author          => 'Romaya <romaya@jkelab.com>',
    dist_abstract        => 'Markdown checking and correction API',
    dist_version_from    => 'lib/Markdown/Tidy.pm',
    license              => 'mit',
    script_files         => ['script/mdtidy'],
    recursive_test_files => 1,
    configure_requires   => {
        'Module::Build'          => '0.4004',
        'Module::Build::SysPath' => '0.20',
    },
    build_requires => {
        'Module::Build::SysPath' => '0.20',
    },
    requires => {
        'B'                    => 0,
        'Carp'                 => 0,
        'Cwd'                  => 0,
        'Encode'               => 0,
        'File::Temp'           => 0,
        'Getopt::Long'         => 0,
        'IO::Any'              => '0.09',
        'JSON::PP'             => 0,
        'Module::Loader'       => '0.05',
        'Moose'                => '2.4000',
        'Moose::Role'          => 0,
        'Path::Tiny'           => '0.150',
        'Pod::Usage'           => 0,
        'Scalar::Util'         => 0,
        'Storable'             => 0,
        'URI::Escape'          => 0,
        'YAML::PP'             => '0.041',
        'YAML::PP::Parser'     => 0,
        'namespace::autoclean' => 0,
        'strict'               => 0,
        'utf8'                 => 0,
        'warnings'             => 0,
    },
    test_requires => {
        'Capture::Tiny'         => '0.48',
        'File::Copy::Recursive' => 0,
        'File::Find'            => 0,
        'File::Path'            => 0,
        'IO::String'            => 0,
        'Monkey::Patch::Action' => '0.061',
        'Test::Dirs'            => '0.07',
        'Test::More'            => 0,
        'Time::HiRes'           => 0,
        'lib'                  => 0,
    },
    meta_merge => {
        'meta-spec' => {version => 2},
        resources   => {
            repository => {
                url  => 'https://github.com/romaya8/mdtidy.git',
                web  => 'https://github.com/romaya8/mdtidy',
                type => 'git',
            },
            bugtracker => {web => 'https://github.com/romaya8/mdtidy/issues'},
        },
        prereqs => {
            develop => {
                requires => {
                    'File::Find'            => 0,
                    'Pod::Coverage::TrustPod' => 0,
                    'Test::CPAN::Meta'       => 0,
                    'Test::More'             => 0,
                    'Test::Pod'              => '1.41',
                    'Test::Pod::Coverage'    => '1.08',
                    'lib'                   => 0,
                },
            },
        },
    },
    add_to_cleanup => ['Markdown-Tidy-*'],
);

$builder->create_build_script;
