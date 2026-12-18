: >chgrp.a
g=$(id -g)
ok 0 '' chgrp "$g" chgrp.a
ok 0 '' chgrp -h "$g" chgrp.a
filt='awk "{print \$4}"'
ok 0 "$g\n" ls -n chgrp.a
filt=
bad 1 '' chgrp nosuchgroup chgrp.a
bad 1 '' chgrp "$g" nosuch
bad 2 '' chgrp "$g"
