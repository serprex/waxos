-- Turns an object from c17 into a wasm library tree-sitter can load:  lua dylink.lua in.o out.wasm
-- link.wa says what's in an object. This
-- - puts a dylink.0 section first: how much memory & table it needs
-- - adds the func __wasm_apply_data_relocs, which fills in the pointers in data
-- - drops the import of the longjmp tag, which tree-sitter doesn't have

local function uleb(n)
	local s = ""
	repeat
		local b = n & 127
		n = n >> 7
		s = s .. string.char(n > 0 and b | 128 or b)
	until n == 0
	return s
end
local function sleb(n)
	local s = ""
	while true do
		local b = n & 127
		n = n // 128
		if n == 0 and b < 64 or n == -1 and b >= 64 then return s .. string.char(b) end
		s = s .. string.char(b | 128)
	end
end
local function text(s) return uleb(#s) .. s end

-- reads s from pos
local function reader(s, pos)
	local r = { pos = pos or 1 }
	function r.byte() r.pos = r.pos + 1; return s:byte(r.pos - 1) end
	function r.uleb()
		local n, shift = 0, 0
		repeat
			local b = r.byte()
			n = n | (b & 127) << shift
			shift = shift + 7
		until b < 128
		return n
	end
	function r.sleb()
		local n, shift, b = 0, 0, nil
		repeat
			b = r.byte()
			n = n | (b & 127) << shift
			shift = shift + 7
		until b < 128
		return b >= 64 and n - (1 << shift) or n
	end
	function r.take(n) r.pos = r.pos + n; return s:sub(r.pos - n, r.pos - 1) end
	function r.text() return r.take(r.uleb()) end
	function r.rest() return s:sub(r.pos) end
	return r
end

local TYPE, IMPORT, FUNC, GLOBAL, EXPORT, ELEM, CODE = 1, 2, 3, 6, 7, 9, 10

local f = assert(io.open(arg[1], "rb"))
local src = f:read("a")
f:close()
assert(src:sub(1, 8) == "\0asm\1\0\0\0", "not a wasm object")

local secs, order, link = {}, {}, nil
local r = reader(src, 9)
while r.pos <= #src do
	local id, body = r.byte(), r.text()
	if id ~= 0 then
		secs[id] = body
		order[#order + 1] = id
	else
		local c = reader(body)
		if c.text() == "waxlink" then link = c end
	end
end
assert(link, "no waxlink section")

-- a section that starts with a count, with one more item
local function append(id, item)
	local c = reader(secs[id])
	local n = c.uleb()
	secs[id] = uleb(n + 1) .. c.rest() .. item
	return n
end

-- imports, less the tag. Tags are numbered apart, so nothing else moves
local nfunc, nglobal = 0, 0
do
	local c = reader(secs[IMPORT])
	local kept, out = 0, {}
	for _ = 1, c.uleb() do
		local from = c.pos
		c.text()
		c.text()
		local kind = c.byte()
		if kind == 0 then c.uleb(); nfunc = nfunc + 1
		elseif kind == 1 or kind == 2 then
			if kind == 1 then c.byte() end
			if c.uleb() & 1 == 1 then c.uleb() end
			c.uleb()
		elseif kind == 3 then c.take(2); nglobal = nglobal + 1
		else c.byte(); c.uleb() end
		if kind ~= 4 then
			kept = kept + 1
			out[kept] = secs[IMPORT]:sub(from, c.pos - 1)
		end
	end
	secs[IMPORT] = uleb(kept) .. table.concat(out)
end

-- where each data is, from the globals: global.get __memory_base, i32.const place, i32.add
local place = {}
do
	local c = reader(secs[GLOBAL])
	for i = nglobal, nglobal + c.uleb() - 1 do
		c.take(5)
		place[i] = c.sleb()
		c.take(2)
	end
end

local size, align = 0, 1
for _ = 1, link.uleb() do
	local g, n, a = link.uleb(), link.uleb(), link.uleb()
	size = math.max(size, place[g] + n)
	align = math.max(align, a)
end
for _ = 1, link.uleb() do link.take(1); link.uleb() end

local code = { "\0" }
for _ = 1, link.uleb() do
	local g, at, to, add = link.uleb(), link.uleb(), link.uleb(), link.sleb()
	-- g to add + g.at=
	code[#code + 1] = "\x23" .. uleb(g) .. "\x23" .. uleb(to) .. "\x41" .. sleb(add) .. "\x6a\x36\0" .. uleb(at)
end
code[#code + 1] = "\x0b"

local type = append(TYPE, "\x60\0\0")
local fn = nfunc + append(FUNC, uleb(type))
append(EXPORT, text("__wasm_apply_data_relocs") .. "\0" .. uleb(fn))
append(CODE, text(table.concat(code)))

local ntab = 0
if secs[ELEM] then
	local c = reader(secs[ELEM])
	c.take(5)
	ntab = c.uleb()
end

local bits = 0
while 1 << bits < align do bits = bits + 1 end
local mem = uleb(size) .. uleb(bits) .. uleb(ntab) .. uleb(0)
local out = { "\0asm\1\0\0\0", "\0", text(text("dylink.0") .. "\1" .. text(mem)) }
for _, id in ipairs(order) do out[#out + 1] = string.char(id) .. text(secs[id]) end

f = assert(io.open(arg[2], "wb"))
f:write(table.concat(out))
f:close()
