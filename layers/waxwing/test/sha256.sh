# examples from FIPS 180-4, & lengths around where the end takes another block
printf 'abc' | ok 0 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\n' sha256
printf '' | ok 0 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n' sha256
printf 'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq' >s.a
ok 0 '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1  s.a\n' sha256 s.a
bad 1 '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1  s.a\n' sha256 nosuch s.a
# a million times a, which is read in parts
awk 'BEGIN { for (i = 0; i < 20000; i++) printf "%050d", 0 }' | tr 0 a >s.b
ok 0 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0  -\n' sha256 - <s.b
