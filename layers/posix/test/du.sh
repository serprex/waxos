mkdir -p du.d/e
printf x >du.d/f
printf y >du.d/e/g
filt='cut -f2'
ok 0 'du.d/e\ndu.d\n' du du.d
ok 0 'du.d/e/g\ndu.d/e\ndu.d/f\ndu.d\n' du -a du.d
ok 0 'du.d\n' du -s du.d
ok 0 'du.d/f\n' du du.d/f
ln du.d/f du.d/h
ok 0 'du.d/e/g\ndu.d/e\ndu.d/f\ndu.d\n' du -a du.d
filt='awk "{print (\$1 >= 0)}"'
ok 0 '1\n' du -sk du.d
filt=
bad 1 '' du nosuch
