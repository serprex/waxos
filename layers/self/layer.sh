# builds the layers inside waxos: cd /src/waxos && sh build.sh LAYER ..
needs=posix
init='sh -i'
build() {
	s=$root/src/waxos
	mkdir -p "$s/lua" "$s/luwa" "$root/test"
	cp -R boot layers build.sh "$s/"
	# what the lua & luwa layers use of their submodules
	cp lua/*.c lua/*.h "$s/lua/"
	cp -R lua/testes "$s/lua/"
	cp -R luwa/rt luwa/package.json "$s/luwa/"
	cp layers/self/test/self.sh "$root/test/"
}
