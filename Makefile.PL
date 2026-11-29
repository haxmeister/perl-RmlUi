use strict;
use warnings;
use Config;
use ExtUtils::MakeMaker;
use Alien::RmlUi 0.02;

my $cxx = $ENV{CXX} || 'c++';
my $cflags = Alien::RmlUi->cflags;
my $libs = Alien::RmlUi->libs;
die "Alien::RmlUi did not provide compiler/linker flags\n"
    unless defined $cflags && length $cflags && defined $libs && length $libs;

WriteMakefile(
    NAME => 'RmlUi',
    VERSION_FROM => 'lib/RmlUi.pm',
    ABSTRACT => 'Native Perl bindings for RmlUi',
    AUTHOR => 'Joshua S. Day',
    LICENSE => 'mit',
    MIN_PERL_VERSION => '5.016',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '7.12',
        'Alien::RmlUi' => '0.02',
    },
    PREREQ_PM => { 'Alien::RmlUi' => '0.02' },
    TEST_REQUIRES => { 'Test::More' => '0.98' },
    CC => $cxx,
    LD => $cxx,
    CCFLAGS => "$Config{ccflags} -std=c++17 $cflags",
    # Preserve archive paths and link order from the Alien. MakeMaker's
    # LIBS parser may discard flags it does not recognize.
    LIBS => [''],
    dynamic_lib => { OTHERLDFLAGS => $libs },
    XSOPT => '-C++',
    clean => { FILES => 'RmlUi.c' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => {
            repository => {
                type => 'git',
                url => 'https://github.com/haxmeister/perl-RmlUi.git',
                web => 'https://github.com/haxmeister/perl-RmlUi',
            },
            bugtracker => { web => 'https://github.com/haxmeister/perl-RmlUi/issues' },
        },
    },
);
