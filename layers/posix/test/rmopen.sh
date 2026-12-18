# A file that's removed or replaced while open stays as it was for whoever has it open
ok 0 'hi\n' sh -c 'echo hi >rof; exec 3<rof; rm rof; cat <&3'
ok 0 'old\n' sh -c 'echo old >roa; exec 3<roa; rm roa; echo new >rob; cat <&3'
ok 0 'old\nnew\n' sh -c 'echo old >roa; echo new >rob; exec 3<roa; mv rob roa; cat <&3; cat roa'
ok 0 'hello\n' sh -c 'exec 3>roa; rm roa; echo hello >rob; echo X >&3; cat rob'
# one of two names
ok 0 'hi\nhi\n' sh -c 'echo hi >rof; ln rof rog; exec 3<rof; rm rof; cat <&3; cat rog'
# two fds, one closed
ok 0 'hi\n' sh -c 'echo hi >rof; exec 3<rof 4<rof; rm rof; exec 3<&-; echo new >rog; cat <&4'
