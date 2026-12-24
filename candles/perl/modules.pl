# Builds the modules Perl comes with, in its source tree. miniperl runs it
#   modules.pl pm    puts those in Perl in lib/, & makes the .pm files that are generated
#   modules.pl xs    builds those in C. perlmain.c starts them, & objects has the files to link
use strict;
use warnings;
use Cwd;
use File::Find;
use File::Copy;
use File::Path 'mkpath';
use File::Basename;
my $top = getcwd;
my $perl = $^X; # its full path
# for other systems, for threads or dlopen, for libraries we don't have, or to test Perl's build
my %skip = map { $_ => 1 } qw(Amiga-ARexx Amiga-Exec DB_File Devel-PPPort GDBM_File IPC-SysV NDBM_File ODBM_File PerlIO-mmap Sys-Syslog Thread-Queue
	Thread-Semaphore VMS-DCLsym VMS-Filespec VMS-Stdio Win32 Win32API-File Win32CORE XS-APItest XS-Typemap threads threads-shared);
my %name = ('PathTools' => 'Cwd', 'Scalar-List-Utils' => 'List::Util');
my @encode = qw(Byte CN EBCDIC JP KR Symbol TW Unicode);
# what isn't in POSIX's headers
my %define = ('Socket' => '-D PF_UNSPEC=AF_UNSPEC -D PF_INET=AF_INET -D PF_INET6=AF_INET6 -D PF_UNIX=AF_UNIX');

sub name_of {
	my $d = shift;
	return "Encode::$1" if $d =~ m,cpan/Encode/(\w+)$,;
	$d = basename($d);
	my $n = $name{$d} // $d;
	$n =~ s/-/::/g;
	$n;
}
sub run { system(@_) == 0 or die "failed in " . getcwd . ": @_\n" }
# puts all of dir $from in $to
sub tree {
	my ($from, $to) = @_;
	find({ no_chdir => 1, wanted => sub {
		return if -d || /\.(?:t|PL|xs|c|h)$/;
		(my $f = $_) =~ s/^\Q$from\E/$to/;
		put($_, $f);
	} }, $from);
}
sub put {
	my ($from, $to) = @_;
	mkpath(dirname($to));
	unlink $to;
	copy($from, $to) or die "$from to $to: $!";
}
sub pm {
	my $d = shift;
	my $n = name_of($d);
	my @n = split /::/, $n;
	my $base = pop @n;
	my $to = join '/', 'lib', @n;
	tree("$d/lib", 'lib') if -d "$d/lib";
	tree("$d/$base", "$to/$base") if -d "$d/$base" && $base ne 'lib';
	put($_, "$to/" . basename($_)) for glob("$d/*.pm $d/*.pod");
}
my %pl = ('dist/lib/lib_pm.PL' => 'lib.pm', 'dist/XSLoader/XSLoader_pm.PL' => 'XSLoader.pm', 'ext/Errno/Errno_pm.PL' => 'Errno.pm',
	'ext/DynaLoader/DynaLoader_pm.PL' => 'DynaLoader.pm', 'ext/Pod-Functions/Functions_pm.PL' => 'Pod/Functions.pm');
sub all_pm {
	pm($_) for grep { !$skip{basename($_)} } glob('cpan/* dist/* ext/*');
	# miniperl has sh do glob, which has no {}
	put("cpan/Encode/$_/$_.pm", "lib/Encode/$_.pm") for @encode;
	for (sort keys %pl) {
		my ($d, $f) = (dirname($_), basename($pl{$_}));
		chdir $d or die;
		# Errno_pm.PL gives cpp errno.c as its input, which c17 only reads by name
		my @e = $d =~ /Errno/ ? ('-MConfig', '-e', 'tied(%Config)->{cppminus} = "errno.c"; do "./Errno_pm.PL"; die $@ if $@') : basename($_);
		run($perl, "-I$top/lib", @e, $d =~ /Functions/ ? "$top/pod/perlfunc.pod" : $f);
		chdir $top;
		put("$d/$f", "lib/$pl{$_}");
	}
}

# builds the module in dir $d. What it's called & its objects go in $d/built
sub xs {
	my $d = shift;
	chdir "$top/$d" or die;
	my ($xs) = glob('*.xs');
	my $mm = { NAME => name_of($d) };
	if (-f 'Makefile.PL') {
		# in a process of its own, as they all define things in main
		open my $p, '-|', $perl, "-I$top/lib", "-I$top/../mm", '-e', <<'P' or die;
			BEGIN { unshift @INC, grep { m,/mm$, } @INC }
			use Config;
			tied(%Config)->{ccflags} .= ' -I ' . ($INC[0] =~ s,mm$,include,r);
			$ENV{PERL_CORE} = 1;
			@ARGV = ('PERL_CORE=1', 'LINKTYPE=static');
			open my $out, '>&', \*STDOUT; open STDOUT, '>&', \*STDERR;
			$0 = 'Makefile.PL';
			do './Makefile.PL'; die $@ if $@;
			my $g = $ExtUtils::MakeMaker::got or die "no WriteMakefile";
			for (qw(NAME VERSION VERSION_FROM DEFINE INC OBJECT)) { print $out "$_ $g->{$_}\n" if defined $g->{$_} }
			print $out "C @{$g->{C}}\n" if $g->{C};
			print $out "XS ", (%{$g->{XS}})[0], "\n" if $g->{XS};
P
		while (<$p>) { chomp; my ($k, $v) = split / /, $_, 2; $mm->{$k} = $v }
		close $p or die "$d/Makefile.PL failed\n";
	}
	$xs = $mm->{XS} if $mm->{XS};
	for my $f (glob('*.fnm')) {
		(my $c = $f) =~ s/fnm$/c/;
		# -O packs them, but gets those of CN, JP, KR & TW wrong, so Perl has it only for the others
		run($perl, "-I$top/lib", "$top/cpan/Encode/bin/enc2xs", '-Q', $d =~ /\/(CN|JP|KR|TW)$/ ? () : '-O', '-o', $c, '-f', $f);
	}
	(my $c = $xs) =~ s/xs$/c/;
	my @maps = map { ('-typemap', $_) } "$top/lib/ExtUtils/typemap", grep { -f } 'typemap';
	run("$perl -I$top/lib $top/lib/ExtUtils/xsubpp @maps $xs >$c");
	my $from = $mm->{VERSION_FROM};
	$from //= (grep { -f } "$top/lib/" . $mm->{NAME} =~ s,::,/,gr . '.pm')[0];
	require "$top/../mm/ExtUtils/MakeMaker.pm";
	my $v = $mm->{VERSION} // MM->parse_version($from);
	my @c = $mm->{C} ? split ' ', $mm->{C} : ($mm->{OBJECT} // '') =~ /O_FILES/ ? glob('*.c') : ($c, map { s/\$\(OBJ_EXT\)|\.o$/.c/r } split ' ', $mm->{OBJECT} // '');
	push @c, map { s/fnm$/c/r } glob('*.fnm') unless ($mm->{OBJECT} // '') =~ /O_FILES/;
	my %seen;
	@c = grep { !$seen{$_}++ } @c;
	my $flags = join ' ', map { $_ // '' } @$mm{qw(DEFINE INC)};
	$flags =~ s/\$\(PERL_INC\)/$top/g;
	$flags =~ s/\$\(LIBC\)//g;
	$flags .= ' ' . ($define{$mm->{NAME}} // '');
	unlink glob('*.o');
	# the shell, as DEFINE is quoted for it
	run("c17 -c $flags -I $top/../include -I $top -D _XOPEN_SOURCE=800 -D 'VERSION=\"$v\"' -D 'XS_VERSION=\"$v\"' @c");
	open my $o, '>', 'built' or die;
	print $o "$_\n" for $mm->{NAME}, map { "$d/" . s/c$/o/r } @c;
	close $o or die;
	chdir $top;
}
sub all_xs {
	# re is the regex engine built again, with debugging
	for (qw(regcomp regcomp_invlist regcomp_study regcomp_trie regcomp_debug regexec)) { copy("$_.c", 'ext/re/' . s/^reg/re_/r . '.c') or die }
	copy($_, "ext/re/$_") for qw(dquote.c invlist_inline.h);
	copy('ext/DynaLoader/dl_none.xs', 'ext/DynaLoader/DynaLoader.xs');
	my @d = @ARGV;
	@d = ((grep { my @x = glob("$_/*.xs"); @x && !$skip{basename($_)} } glob('cpan/* dist/* ext/*')),
		map { "cpan/Encode/$_" } @encode) unless @d;
	run($perl, '-Ilib', 'mkppport');
	# 8 at a time
	my ($bad, $n, @todo) = (0, 0, @d);
	while (@todo || $n) {
		if (@todo && $n < 8) {
			my $d = shift @todo;
			defined(my $pid = fork) or die "fork: $!";
			if (!$pid) { eval { xs($d); 1 } or do { print STDERR "$d: $@"; exit 1 }; exit 0 }
			$n++;
			next;
		}
		wait;
		$n--;
		$bad = 1 if $?;
	}
	die "not all modules can be built\n" if $bad;
	require ExtUtils::Miniperl;
	my (@objects, @built);
	for my $d (@d) {
		open my $f, '<', "$d/built" or die;
		chomp(my ($n, @o) = <$f>);
		push @built, $n;
		push @objects, @o;
	}
	ExtUtils::Miniperl::writemain(\'perlmain.c', @built);
	open my $f, '>', 'objects' or die;
	print $f "$_\n" for @objects;
	close $f or die;
}
my $do = shift;
$do eq 'pm' ? all_pm() : all_xs();
