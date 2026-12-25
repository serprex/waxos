# POSIX's User Portability Utilities option: ex & vi, mailx, crontab, man, more, talk, & fc, jobs, fg & bg, which are a plugin for sh
needs=posix
init='env MAIL=/var/mail/root sh /lib/boot.sh sh -i'
wa='
layers/posix-upe/plug/sh.wa lib/sh/upe.wasm
layers/posix-upe/lib/line.wa lib/mailx/line
'
build() {
	# vi is ex, by its name
	cp "$root/bin/ex" "$root/bin/vi"
	cp layers/posix-upe/lib/*.awk "$root/lib/"
	# new mail, & what crontab was given
	mkdir -p "$root/test" "$root/var/mail" "$root/var/spool/cron"
	cp layers/posix-upe/test/*.sh "$root/test/"
}
