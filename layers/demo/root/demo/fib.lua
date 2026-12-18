-- hot loops get compiled to wasm by luwa's JIT, then to x86 by Cranelift, in ring 0
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local t = os.clock()
print("fib(27) =", fib(27), string.format("%.2fs", os.clock() - t))
local f = io.open("/tmp/out.txt", "w") f:write("written by lua\n") f:close()
print(io.open("/tmp/out.txt"):read("a"))
