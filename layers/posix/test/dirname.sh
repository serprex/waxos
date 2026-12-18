ok 0 '/a/b\n' dirname /a/b/c
ok 0 '/a\n' dirname /a//b//
ok 0 '.\n' dirname f
ok 0 '/\n' dirname /f
ok 0 '/\n' dirname //
ok 0 '.\n' dirname ''
