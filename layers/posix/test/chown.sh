: >chown.a
me=$(id -u)
g=$(id -g)
ok 0 '' chown "$me" chown.a
ok 0 '' chown "$me:$g" chown.a
ok 0 '' chown ":$g" chown.a
ok 0 '' chown -R "$me" chown.a
filt='awk "{print \$3, \$4}"'
ok 0 "$me $g\n" ls -n chown.a
filt=
bad 1 '' chown nosuchuser chown.a
bad 1 '' chown "$me:nosuchgroup" chown.a
bad 1 '' chown "$me" nosuch
bad 2 '' chown "$me"
