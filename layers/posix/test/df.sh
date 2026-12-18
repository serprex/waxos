filt='sed 1q'
ok 0 'Filesystem 512-blocks Used Available Capacity Mounted on\n' df
ok 0 'Filesystem 1024-blocks Used Available Capacity Mounted on\n' df -k .
filt='sed 1d | wc -l | tr -d " "'
ok 0 '2\n' df . /
filt=
bad 1 'Filesystem 512-blocks Used Available Capacity Mounted on\n' df nosuch
