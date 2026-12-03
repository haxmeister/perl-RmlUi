#!/bin/sh
# Run from the repository root after make dist.
set -eu
archive=${1:?usage: sh tools/check-dist.sh ARCHIVE.tar.gz}
root=${archive##*/}
root=${root%.tar.gz}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
tar -tzf "$archive" > "$work/members"
perl -MExtUtils::Manifest -e '
    use strict;
    use warnings;
    my ($root, $members) = @ARGV;
    my %expected = %{ExtUtils::Manifest::maniread("MANIFEST")};
    $expected{$_} = 1 for qw(META.json META.yml);
    my $skip = ExtUtils::Manifest::maniskip();
    for my $file (sort keys %expected) {
        die "Excluded file in MANIFEST: $file\n" if $skip->($file);
    }
    open my $fh, "<", $members or die "$members: $!";
    while (my $path = <$fh>) {
        chomp $path;
        next if $path eq "$root/";
        die "Unexpected archive path: $path\n" unless $path =~ s{^\Q$root\E/}{};
        die "Excluded archive path: $path\n" if $skip->($path);
        next if $path =~ m{/$};
        die "Unexpected or duplicate archive file: $path\n" unless exists $expected{$path};
        delete $expected{$path};
    }
    die "Missing archive files: " . join(", ", sort keys %expected) . "\n" if %expected;
    print "PASS: clean distribution archive ($root)\n";
' "$root" "$work/members"
