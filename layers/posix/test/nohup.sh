ok 0 'hi\n' nohup echo hi
ok 0 'still\n' nohup sh -c 'kill -HUP $$; echo still'
ok 5 '' nohup sh -c 'exit 5'
bad 127 '' nohup nosuchcmd
bad 127 '' nohup
