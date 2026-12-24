-- What Lua's own tests skip as not portable, with only sh & lua to run: sh has no echo of its own
local function same(want, ...)
	local got = table.concat({ tostring((...)), select(2, ...) }, " ")
	assert(got == want, got)
end
same("true exit 0", os.execute("exit 0"))
same("nil exit 3", os.execute("exit 3"))
same("nil exit 127", os.execute("nosuchcommand 2>/dev/null"))
assert(os.execute())

local lua = arg[-1]
local f = assert(io.popen(lua .. " -e 'print(\"one\\ntwo\")'; exit 5"))
assert(f:read("a") == "one\ntwo\n")
same("nil exit 5", f:close())
local name = os.tmpname()
f = assert(io.popen(lua .. " -e 'print(\"got \" .. io.read())' >" .. name, "w"))
f:write("a line\n")
same("true exit 0", f:close())
f = assert(io.open(name))
assert(f:read("a") == "got a line\n" and f:close() and os.remove(name))
assert(not io.open(name) and not io.open(""))

-- a script & a prompt on stdin
local function pipe(s, args)
	f = assert(io.open(name, "w"))
	assert(f:write(s, "\n") and f:close())
	f = assert(io.popen(lua .. args .. " <" .. name .. " 2>&1"))
end
pipe("print(#arg, ...)", " - a b")
assert(f:read("a") == "2\ta\tb\n" and f:close())
same("nil exit 20", os.execute(lua .. " -e 'os.exit(20, true)'"))
same("nil exit 1", os.execute(lua .. " -e 'error()' 2>/dev/null"))
pipe("1 + 1", " -i")
assert(f:read("a"):find("> 2\n", 1, true) and f:close())

os.remove(name)

f = assert(io.tmpfile())
assert(f:write("x") and f:seek("set") == 0 and f:read("a") == "x" and f:close())
assert(os.getenv("PATH") and os.time() > 1e9 and os.date("!%Y-%m-%d %X", 0) == "1970-01-01 00:00:00")
print("os.lua OK")
