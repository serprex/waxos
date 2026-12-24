package ExtUtils::MakeMaker;
# In place of the real one while modules.pl builds. A module's Makefile.PL runs as it is, but there's no makefile: what it asks for goes in $got
use strict;
use warnings;
use File::Spec;
our $VERSION = '7.70';
our $got;
sub import {
	no strict 'refs';
	*{caller() . "::$_"} = \&$_ for qw(WriteMakefile prompt);
}
sub prompt { $_[1] }
sub WriteMakefile {
	$got = bless { @_, PERL_CORE => 1 }, 'MM';
	# Encode's parts write their .xs & the lists of their tables here
	$got->MY::post_initialize if defined &MY::post_initialize;
	$got->MY::postamble if defined &MY::postamble;
}
package MM;
our @ISA = 'File::Spec';
# the version in a .pm, as MakeMaker finds it
sub parse_version {
	my $file = $_[1];
	open my $f, '<', $file or die "$file: $!";
	while (<$f>) {
		return $2 if /^\s*(package|class)\s+\w[\w:']*\s+(v?[0-9._]+)\s*[;{:]/;
		next unless /([\$*])(([\w:']*)\bVERSION)\b.*(?<![<>=!])=(?!=)/;
		my $v = eval qq{package MM::version; no strict; no warnings; our \$VERSION; local $1$2; \$$2 = undef; do { $_ }; \$$2};
		return $v if defined $v;
	}
	die "$file has no version";
}
1;
