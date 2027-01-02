#!/usr/bin/env lua
-- Language server for .wa & .w0 assembly. Wants Lua 5.3 or later, & find.
--   lua lsp.lua               speaks LSP over stdio
--   lua lsp.lua index FILE..  writes the files' symbols as JSON
-- Has hover, go to definition, completion & document symbols.
-- Ops come from the table in boot/wa.w0. WA_W0 says where that is, if it isn't found.
-- Source is read as written, so names made by expanding a macro aren't known.

-- JSON. null is read as nil. Tables made with list() are written as arrays

local LIST = {}
local function list(t) return setmetatable(t or {}, LIST) end
local NULL = {}

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function encode(v)
	if v == NULL then return "null" end
	if type(v) == "string" then
		return '"' .. v:gsub('[%c"\\]', function(c) return ESC[c] or ("\\u%04x"):format(c:byte()) end) .. '"'
	elseif type(v) ~= "table" then return tostring(v) end
	local out = {}
	if getmetatable(v) == LIST then
		for i, x in ipairs(v) do out[i] = encode(x) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for k, x in pairs(v) do out[#out + 1] = encode(k) .. ":" .. encode(x) end
	return "{" .. table.concat(out, ",") .. "}"
end

local UNESC = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local function decode(s)
	local pos = 1
	local value
	local function ws() pos = s:find("[^ \t\r\n]", pos) or #s + 1 end
	local function str()
		local out = {}
		pos = pos + 1
		while true do
			local e = s:find('["\\]', pos) or error("unterminated string")
			out[#out + 1] = s:sub(pos, e - 1)
			if s:sub(e, e) == '"' then pos = e + 1; return table.concat(out) end
			local c = s:sub(e + 1, e + 1)
			pos = e + 2
			if c == "u" then
				local u = tonumber(s:sub(pos, pos + 3), 16)
				pos = pos + 4
				-- two \u make one character past U+FFFF
				local lo = u >= 0xD800 and u < 0xDC00 and s:match("^\\u(%x%x%x%x)", pos)
				if lo then
					u = 0x10000 + (u - 0xD800) * 0x400 + tonumber(lo, 16) - 0xDC00
					pos = pos + 6
				end
				out[#out + 1] = utf8.char(u)
			else out[#out + 1] = UNESC[c] or c end
		end
	end
	function value()
		ws()
		local c = s:sub(pos, pos)
		if c == '"' then return str() end
		if c == "{" or c == "[" then
			local close, t, n = c == "{" and "}" or "]", {}, 0
			pos = pos + 1
			ws()
			if s:sub(pos, pos) == close then pos = pos + 1; return t end
			while true do
				local k
				if c == "{" then
					ws()
					k = str()
					ws()
					pos = pos + 1
				else
					n = n + 1
					k = n
				end
				t[k] = value()
				ws()
				local d = s:sub(pos, pos)
				pos = pos + 1
				if d == close then return t end
				if d ~= "," then error("bad JSON") end
			end
		end
		local w = s:match("^[%w.+-]+", pos) or error("bad JSON")
		pos = pos + #w
		if w == "true" then return true elseif w == "false" then return false elseif w == "null" then return nil end
		return tonumber(w)
	end
	return value()
end

-- Paths

local function normal(path)
	local out = {}
	for part in path:gmatch("[^/]+") do
		if part == ".." and #out > 0 and out[#out] ~= ".." then out[#out] = nil
		elseif part ~= "." then out[#out + 1] = part end
	end
	return (path:sub(1, 1) == "/" and "/" or "") .. table.concat(out, "/")
end
local function frompath(path)
	return "file://" .. path:gsub("[^%w/._~-]", function(c) return ("%%%02X"):format(c:byte()) end)
end
local function topath(uri)
	local p = uri:gsub("^file://[^/]*", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
	return normal(p)
end
local function dirof(path) return path:match("^(.*/)") or "" end
local function shq(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local function readfile(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local s = f:read("a")
	f:close()
	return s
end

-- Ops. OPS[name] is the kind of operands it takes

local OPS = {}
local OPERANDS = {
	BT = "[:type..] [$label]", TG = "tag", L = "$label", BRT = "$label,$label..", F = "func", T = "type",
	TRY = "[:type..] [$label] [catch tag $label | catch_ref tag $label | catch_all $label | catch_all_ref $label]..",
	TF = "type field", TT = "type type", TN = "type count", TD = "type data", TS = 'type "text"', TI = "type",
	DL = "data", VT = "valtype", X = "local", G = "global", I32 = "number", I64 = "number", F32 = "number",
	F64 = "number", M = "[offset=N] [align=N] [mem=M]", ML = "[offset=N] [align=N] [mem=M] lane", MA = "[offset=N] [mem=M]", LN = "lane", SHUF = "lane x16",
	V128 = "shape numbers..", H = "heaptype", R = "&type or ?type", BC = "$label reftype reftype",
	ME = "[mem=M]", MM = "[mem=TO,FROM]", DA = "data", DM = "data [mem=M]", TB = "table", TBB = "table table", TBT = "table type",
	TBE = "table elem", E = "elem", TE = "type elem", AS = "*layout or i32",
}
local WORDS = {
	["while"] = "while [$label] cond do .. end\nRuns the body while cond is true",
	["for"] = "for [$label] i bound do .. end\nRuns the body for i from where it is up to bound-1. br $label goes back without adding 1",
	["do"] = "Starts the body of a while or for",
	["then"] = "else cond then\nAn if that's the rest of an else, sharing its end",
	["switch"] = "switch [$label] value case A .. case B case C .. default .. end\nCases don't fall through, except empty ones",
	["case"] = "case VALUE, in a switch",
	["default"] = "The switch's body for any other value",
	["local"] = "local name:type ..",
	["let"] = "let name\nA local of the type of what's on the stack, set to that. It lasts to the end of its block",
	["oneof"] = "oneof v { A B .. }\n1 if v, one token, is one of the constants, else 0",
	["macro"] = "macro NAME[params..] { body }\nNAME[args..] uses it. @param is the arg, @@ a number new to each expansion",
	["include"] = 'include "file"\nFrom this file\'s directory, once',
	["const"] = "const NAME=value NAME= ..\nWith no value it's 1 more than the one before, or 0",
	["const?"] = "const? NAME=value\nA const, unless there is one",
	["when"] = "when N\nLeaves out what comes after it when N is 0, up to the next one",
	["header"] = "header NAME { funcs.. }\nMakes data NAME_types & NAME_imports, & consts NAME_count & NAME_func",
	["type"] = "type NAME func:results.. [open] [sub=SUPER] params\ntype NAME struct [open] [sub=SUPER] { [mut] name:type .. }\ntype NAME array [open] [sub=SUPER] [mut] type",
	["layout"] = "layout NAME[:LAYOUT] { name:type, name:void or bytes to skip .. }\nA record in memory. *NAME is the type of its address, NAME in ( ) its size, & NAME.field where a field is",
	["as"] = "as *LAYOUT or i32\nTakes the i32 on the stack as the address of one, or a *LAYOUT as a plain i32",
	["rec"] = "rec { types.. }\nA group of types of their own",
	["func"] = "func NAME:results.. params code.. end\nfunc NAME:FUNCTYPE names.. code.. end",
	["import"] = 'import func NAME:results.. "mod" "field" params\nimport global NAME:type "mod" "field" [fixed]\nimport memory NAME[:i64] "mod" "field" min [max] [shared]\nimport table NAME:[i64:]type "mod" "field" min [max]\nimport tag NAME "mod" "field" params',
	["global"] = "global NAME:type [fixed] [= code.. end]",
	["string"] = 'string NAME TYPE "text"\nA global holding one array of the text\'s bytes',
	["data"] = "data NAME [mem=M] [at=offset] items..\ndata NAME passive items..\nItems are strings or bytes. at= alone takes code up to its end",
	["ops"] = "ops NAME [at=offset] \"=6a- :ii:i i32.add ..\"\nData that's also a table of ops: opcodes from 6a on, the kind of what follows them, & the types they take & give",
	["reserve"] = "reserve NAME bytes or LAYOUT\nRoom in dataspan with no data in it. With a layout NAME.field works",
	["dataspan"] = "dataspan from to\nWhere data & reserves without at= go",
	["tag"] = "tag NAME params\nAn exception tag",
	["memory"] = "memory NAME[:i64] min [max] [shared]",
	["table"] = "table NAME:[i64:]type min [max] [= code.. end]\ntable NAME:[i64:]type { items.. }\nItems are funcs, or = code.. end",
	["elem"] = "elem NAME:type [table=T at=offset] { items.. }\nItems are funcs, or = code.. end",
	["custom"] = 'custom "name" [before=section] items..\nItems are strings or bytes',
	["export"] = 'export NAME ["as"]',
	["start"] = "start FUNC",
	["object"] = "object\nMakes a module for a linker: memory is imported, & data & reserves are globals",
}

-- The kinds in wa.w0's table of ops, as OPERANDS has them
local KINDS = {
	["-"] = "", B = "BT", l = "", G = "TG", L = "L", b = "BRT", F = "F", T = "T", Y = "TRY", V = "VT", X = "X", g = "G", M = "M", Z = "ME", z = "MM", a = "MA", ["."] = "",
	["0"] = "M", ["1"] = "M", ["2"] = "M", ["3"] = "M", ["4"] = "M", x = "TB", y = "TBB", k = "TBT", u = "TBE", v = "E", R = "TE", [","] = "DA", [";"] = "DM",
	I = "I32", J = "I64", Q = "F32", D = "F64", W = "V128", H = "H", P = "TF", A = "TT", N = "TN", d = "TD", C = "R", q = "BC", j = "LN", m = "ML",
	U = "SHUF", i = "TI", n = "DL", S = "TS", ["+"] = "", ["*"] = "AS",
}
local function loadops(root)
	local here = dirof(arg[0])
	local src
	for _, p in ipairs { os.getenv("WA_W0") or "", root .. "/boot/wa.w0", root .. "/src/waxos/boot/wa.w0", here .. "../boot/wa.w0" } do
		src = p ~= "" and readfile(p)
		if src then break end
	end
	local ops = src and ("\n" .. src):match("\ndata d_ops[^\n]*\n(.-\\0\")")
	if not ops then io.stderr:write("lsp.lua: no wa.w0, so no ops. Set WA_W0\n"); return end
	local kind
	for text in ops:gmatch('"([^"]*)"') do
		for w in text:gsub("\\0", ""):gmatch("%S+") do
			local k = w:match("^=%x%x+(.)$")
			if k then kind = KINDS[k]
			elseif w:find("^:.") then -- the types of those after it
			elseif kind then OPS[w] = kind end
		end
	end
end

-- Reading a file. A symbol has kind, name, path, l & c (from 1), detail, doc, & maybe:
--   ty            type of a local, global or field
--   fields, sup   of a struct, & fields of a layout
--   from, to      lines a local, label or macro param is known in, or a func's own lines

local FILES = {}      -- path -> { lines, toks, byline, syms, scoped, order, declat, includes }
local SCOPE = {}      -- cache of scope()

local DECL = {}
for w in ("macro type layout func import global string const data reserve tag include memory export header dataspan start object ops rec table elem custom const? when"):gmatch("%S+") do DECL[w] = true end
local OPENER = {}
for w in ("block loop if try_table while for switch then"):gmatch("[%a_]+") do OPENER[w] = true end
local SHORT = {}
for w in ("i32 i64 f32 f64 v128 exnref arrayref structref i31ref eqref anyref externref funcref nullref nullexternref nullfuncref nullexnref"):gmatch("%w+") do SHORT[w] = true end
local function isvt(t) return t and (SHORT[t] or t:find("^[&?*][%a_][%w_.]*$")) end

-- the name in name:type.., & the type
local function base(s) return s:match("^([%a_][%w_.]*):") or s end
local function typeof(s) return s:match("^[%a_][%w_.]*:(.+)$") end
-- block:i32 & the like, which look like params
local function opens(s) return s:find(":", 2, true) and (OPENER[base(s)] or OPS[base(s)] == "BT") end

-- Same tokens as wa's scan, but the words in a ( ) are each a token, & a const's NAME= is one, apart from its value.
-- Returns where a comment starts, if there's one
local function scan(s, l, toks)
	local i, depth = 1, 0
	while true do
		i = s:find("[^ \t\r]", i)
		if not i then return end
		local c = s:sub(i, i)
		if c == "#" then return i end
		local e
		local last = toks[#toks]
		-- right after a const's NAME= is its value
		local value = toks.consts and depth == 0 and last.l == l and last.c + #last.t == i and last.t:find("^[%a_][%w_]*=$")
		local name = toks.consts and depth == 0 and not value and s:match("^[%a_][%w_]*=", i)
		if name then e = i + #name - 1
		elseif c == '"' or c == "'" then
			e = i + 1
			while e <= #s and s:sub(e, e) ~= c do
				e = e + (s:sub(e, e) == "\\" and 2 or 1)
			end
			e = math.min(e, #s)
		else
			e = (s:find(depth > 0 and '[ \t\r#"()]' or '[ \t\r#"(%]]', i) or #s + 1) - 1
			-- NAME[ & ] are words
			if depth == 0 then e = c == "]" and i or math.min(s:find("[", i, true) or e, e) end
			-- the ( goes with what's before it, as in offset=(
			if s:sub(e + 1, e + 1) == "(" then
				e = e + 1
				depth = depth + 1
			elseif c == ")" and depth > 0 then
				e = i
				depth = depth - 1
			end
		end
		toks[#toks + 1] = { t = s:sub(i, e), l = l, c = i }
		-- whether the next word can be a const's NAME=
		local w = toks[#toks].t
		if w == "const" or w == "const?" then toks.consts = true
		elseif not name and not value and depth == 0 and w ~= ")" then toks.consts = false end
		i = e + 1
	end
end

local function parse(path, text)
	local f = { path = path, lines = {}, toks = {}, byline = {}, syms = {}, scoped = {}, order = {}, declat = {}, includes = {} }
	local toks, notes = f.toks, {}
	for line in (text .. "\n"):gmatch("(.-)\n") do
		local l, first = #f.lines + 1, #toks + 1
		f.lines[l] = line
		local at = scan(line, l, toks)
		local here = {}
		for i = first, #toks do here[#here + 1] = i end
		f.byline[l] = here
		if at then notes[l] = { text = line:sub(at):gsub("^#+ ?", ""):gsub("\r$", ""), alone = #here == 0 } end
	end
	local function t(i) return toks[i] and toks[i].t or "" end
	local function join(i, j)
		local out = {}
		for k = i, math.min(j, #toks) do out[#out + 1] = t(k) end
		local s = table.concat(out, " "):gsub("%[ ", "["):gsub(" %]", "]")
		return #s > 600 and s:sub(1, 600) .. " .." or s
	end
	-- the comment lines right above, or else the one at the end of the line
	local function docat(l)
		local out, k = {}, l - 1
		while notes[k] and notes[k].alone do table.insert(out, 1, notes[k].text); k = k - 1 end
		if #out == 0 and notes[l] then out[1] = notes[l].text end
		return table.concat(out, "\n")
	end
	local function add(kind, i, name, detail, doc, more)
		local tok = toks[i]
		if not tok or name == "" then return {} end
		local s = more or {}
		s.kind, s.name, s.path, s.l, s.c, s.detail, s.doc = kind, name, path, tok.l, tok.c, detail, doc
		f.declat[tok.l .. ":" .. tok.c] = f.declat[tok.l .. ":" .. tok.c] or s
		if s.from and kind ~= "func" then f.scoped[#f.scoped + 1] = s
		else
			f.syms[name] = f.syms[name] or {}
			table.insert(f.syms[name], s)
			f.order[#f.order + 1] = s
		end
		return s
	end
	-- index of the } closing the { at i
	local function close(i)
		local depth = 0
		for k = i, #toks do
			if t(k) == "{" then depth = depth + 1
			elseif t(k) == "}" then
				depth = depth - 1
				if depth == 0 then return k end
			end
		end
		return #toks
	end
	-- gives s the fields between the { at i & the } at e
	local function addfields(s, i, e)
		s.fields = {}
		for k = i + 1, e - 1 do
			local name, ty = t(k):match("^([%a_][%w_]*):(.+)$")
			if name then
				local fd = { kind = "field", name = name, path = path, l = toks[k].l, c = toks[k].c, ty = ty, doc = "",
					detail = s.name .. " { " .. (t(k - 1) == "mut" and "mut " or "") .. t(k) .. " }" }
				if notes[fd.l] then fd.doc = notes[fd.l].text end
				s.fields[#s.fields + 1] = fd
				f.declat[fd.l .. ":" .. fd.c] = fd
			end
		end
	end
	-- how func name:type.. is called, as f/2
	local function callname(name, n)
		return base(name) .. "/" .. n
	end
	-- index of a signature's last token, when it starts at i
	local function sigend(i)
		while isvt(t(i)) or isvt(typeof(t(i))) and not opens(t(i)) do i = i + 1 end
		return i - 1
	end
	local function lineend(i)
		local k = i
		while toks[k + 1] and toks[k + 1].l == toks[i].l do k = k + 1 end
		return k
	end
	local recend = 0 -- where the rec we're in ends
	local function isdecl(i)
		local tok = toks[i]
		return DECL[tok.t] and (tok.c == 1 or tok.t == "macro" and f.byline[tok.l][1] == i or tok.t == "type" and i < recend)
	end
	-- names in the func whose tokens are i to j
	local function inside(i, j, sig)
		local from, to = toks[i].l, j < #toks and math.max(toks[i].l, toks[j + 1].l - 1) or #f.lines
		local k = i
		local open = { false } -- a false for each block, & the lets in it
		while k <= j do
			local p = t(k)
			local islocal = p == "local"
			if islocal or k == i + 2 and k <= sig then
				k = islocal and k + 1 or k
				while k <= j and (islocal or k <= sig) do
					local name, ty = t(k):match("^([%a_][%w_]*):(.+)$")
					if not name and (islocal or not isvt(t(k))) or opens(t(k)) then break end
					if name then add("local", k, name, (islocal and "local " or "param ") .. t(k), "", { ty = ty, from = from, to = to }) end
					k = k + 1
				end
				if not islocal then k = math.max(k, i + 3) end
			elseif p == "let" and k < j then
				add("local", k + 1, t(k + 1), "let " .. t(k + 1), "", { let = k, from = toks[k].l, to = to })
				local s = f.scoped[#f.scoped]
				open[#open + 1] = s
				k = k + 2
			else
				-- a let lasts until its block's end
				if p == "end" or p == "else" or p == "case" or p == "default" then
					while open[#open] do table.remove(open).to = toks[k].l end
					if p == "end" then table.remove(open) end
					if p == "end" and #open == 0 then open[1] = false end
				elseif OPENER[base(p)] or base(p) == "if" then
					if p ~= "then" then open[#open + 1] = false end
				end
				if OPENER[base(p)] and t(k + 1):sub(1, 1) == "$" then
					add("label", k + 1, t(k + 1), p .. " " .. t(k + 1), "", { from = toks[k].l, to = to })
				end
				k = k + 1
			end
		end
		return from, to
	end

	local i = 1
	while i <= #toks do
		local w, n = t(i), i + 1
		local doc = docat(toks[i].l)
		if not isdecl(i) then i = i + 1
		elseif w == "macro" then
			local open = n + 1
			while open < #toks and t(open) ~= "{" do open = open + 1 end
			local e = close(open)
			add("macro", n, t(n), join(i, e), doc)
			for k = n + 1, open - 2 do
				add("param", k, t(k), "macro param " .. t(k), "", { from = toks[i].l, to = toks[e].l })
			end
			i = e + 1
		elseif w == "func" then
			local e, sig = n, sigend(n + 1)
			-- with a func type's name for its results, the names of its params come next
			local ty = typeof(t(n))
			ty = ty and f.syms[ty] and f.syms[ty][1]
			local named = ty and ty.kind == "type" and ty.params or 0
			while toks[e + 1] and not (isdecl(e + 1) and t(e + 1) ~= "macro") do e = e + 1 end
			local s = add("func", n, base(t(n)), join(i, sig), doc)
			s.call = callname(t(n), named > 0 and named or sig - n)
			s.from, s.to = inside(i, e, sig)
			for k = n + 1, math.min(n + named, e) do
				add("local", k, t(k), "param " .. t(k), "", { from = s.from, to = s.to })
			end
			-- go on inside, for macros there
			i = n + 1
		elseif w == "rec" then
			recend = close(n)
			i = n + 1
		elseif w == "layout" then
			local s, e = add("layout", n, base(t(n)), "", doc), close(n + 1)
			local sup = typeof(t(n))
			s.sup = sup and "*" .. sup
			addfields(s, n + 1, e)
			s.detail = join(i, e)
			i = e + 1
		elseif w == "type" then
			local s = add("type", n, t(n), "", doc)
			local e
			if base(t(n + 1)) == "func" then
				e = n + 2
				while t(e) == "open" or t(e):find("^sub=") do e = e + 1 end
				s.params = sigend(e) - e + 1
				e = e + s.params - 1
			else
				e = n + 2
				while t(e) == "open" or t(e):find("^sub=") do
					s.sup = t(e):match("^sub=(.+)") or s.sup
					e = e + 1
				end
				if t(n + 1) == "struct" then
					local last = close(e)
					addfields(s, e, last)
					e = last
				elseif t(e) == "mut" then e = e + 1 end
			end
			s.detail = join(i, e)
			i = e + 1
		elseif w == "import" then
			local kind, e = t(n), n + 3
			if kind == "func" or kind == "tag" then e = sigend(n + 4)
			else e = lineend(i) end
			local s = add(kind, n + 1, base(t(n + 1)), join(i, e), doc, { ty = kind == "global" and typeof(t(n + 1)) or nil })
			if kind == "func" then s.call = callname(t(n + 1), e - n - 3) end
			i = e + 1
		elseif w == "global" then
			add("global", n, base(t(n)), join(i, lineend(i)), doc, { ty = typeof(t(n)) })
			i = n + 1
		elseif w == "string" then
			add("global", n, t(n), join(i, n + 2), doc, { ty = "&" .. t(n + 1) })
			i = n + 3
		elseif w == "const" or w == "const?" then
			if not t(n):find("=$") then
				-- as w0 has it
				local e = t(n + 1) == "(" and lineend(i) or n + 1
				add("const", n, t(n), join(i, e), doc)
				i = e + 1
			else
				local from, more = "0", 0 -- the last value given, & how far past it this one is
				while t(n):find("^[%a_][%w_]*=$") do
					local k, e = n, n
					local v = toks[n + 1]
					if v and v.l == toks[n].l and v.c == toks[n].c + #t(n) then
						e = n + 1
						local depth = 0
						while true do
							if t(e):find("%($") then depth = depth + 1 elseif t(e) == ")" then depth = depth - 1 end
							if depth == 0 or e >= #toks then break end
							e = e + 1
						end
						from, more = join(n + 1, e), 0
					end
					local num = math.tointeger(tonumber(from))
					local value = more == 0 and from or num and tostring(num + more) or from .. "+" .. more
					local own = toks[k].l ~= toks[i].l and docat(toks[k].l) or ""
					add("const", k, t(k):sub(1, -2), w .. " " .. t(k) .. value, own ~= "" and own or doc)
					more = more + 1
					n = e + 1
				end
				i = n
			end
		elseif w == "header" then
			local e = close(n + 1)
			local all = join(i, e)
			add("data", n, t(n) .. "_types", all, doc)
			add("data", n, t(n) .. "_imports", all, doc)
			add("const", n, t(n) .. "_count", all, doc)
			for k = n + 2, e - 1 do add("const", k, t(n) .. "_" .. t(k), all, doc) end
			-- the names listed are funcs, not the consts made from them
			for k = n + 2, e - 1 do f.declat[toks[k].l .. ":" .. toks[k].c] = nil end
			i = e + 1
		elseif w == "data" or w == "ops" or w == "reserve" then
			local s = add("data", n, t(n), join(i, lineend(i)), doc)
			if w == "reserve" and t(n + 1):find("^[%a_]") then s.ty = "*" .. t(n + 1) end
			i = n + 1
		elseif w == "memory" or w == "table" or w == "elem" then
			add(w, n, base(t(n)), join(i, lineend(i)), doc)
			i = n + 1
		elseif w == "tag" then
			local e = sigend(n + 1)
			add("tag", n, base(t(n)), join(i, e), doc)
			i = e + 1
		elseif w == "include" then
			local to = t(n):match('^"(.*)"$')
			if to then f.includes[#f.includes + 1] = normal(to:sub(1, 1) == "/" and to or dirof(path) .. to) end
			i = n + 1
		else i = n + 1 end
	end
	return f
end

-- Reads path & what it includes, unless that's done already. text is an open document's
local function load(path, text)
	if FILES[path] and not text then return FILES[path] end
	text = text or readfile(path)
	if not text then return nil end
	local f = parse(path, text)
	FILES[path] = f
	SCOPE = {}
	for _, to in ipairs(f.includes) do load(to) end
	return f
end

-- Looking up names

-- Files whose names path can use. First itself & what it includes, then in a second list
-- the rest of any program that includes it
local function scope(path)
	if SCOPE[path] then return SCOPE[path] end
	local seen, own, rest = {}, {}, {}
	local function walk(p, out)
		if seen[p] or not FILES[p] then return end
		seen[p] = true
		out[#out + 1] = FILES[p]
		for _, to in ipairs(FILES[p].includes) do walk(to, out) end
	end
	walk(path, own)
	local parents = {}
	for p, f in pairs(FILES) do
		for _, to in ipairs(f.includes) do
			parents[to] = parents[to] or {}
			table.insert(parents[to], p)
		end
	end
	local up, queue = { [path] = true }, { path }
	local k = 1
	while queue[k] do
		for _, p in ipairs(parents[queue[k]] or {}) do
			if not up[p] then up[p] = true; queue[#queue + 1] = p end
		end
		k = k + 1
	end
	table.sort(queue)
	for _, p in ipairs(queue) do walk(p, rest) end
	SCOPE[path] = { own, rest }
	return SCOPE[path]
end

-- Symbols called name of one of the kinds. More than one when programs sharing path each have their own
local function find(path, name, kinds)
	local out = {}
	for _, files in ipairs(scope(path)) do
		for _, f in ipairs(files) do
			for _, s in ipairs(f.syms[name] or {}) do
				if kinds[s.kind] then out[#out + 1] = s end
			end
		end
		if #out > 0 then return out end
	end
	return out
end

-- The local, label or macro param called name at line l. The last one before l wins, for labels used twice
local function scoped(f, name, l, kind)
	local best
	for _, s in ipairs(f.scoped) do
		if s.name == name and s.kind == kind and s.from <= l and l <= s.to then best = s end
	end
	return best
end

-- the fields of struct tname, or of a layout for *tname. It can start with & or ? too
local function fieldsof(path, tname, out, depth)
	out, depth = out or {}, depth or 0
	local ty = find(path, tname:gsub("^[&?*]", ""), { [tname:find("^%*") and "layout" or "type"] = true })[1]
	if not ty or depth > 50 then return out end
	if ty.sup then fieldsof(path, ty.sup, out, depth + 1) end
	for _, fd in ipairs(ty.fields or {}) do out[#out + 1] = fd end
	return out
end
local function field(path, tname, name)
	for _, fd in ipairs(fieldsof(path, tname)) do
		if fd.name == name then return fd end
	end
end

local VAR = { global = true }
local ANY = { { macro = true, const = true }, { global = true }, { func = true }, { data = true }, { tag = true, memory = true, table = true, elem = true }, { type = true, layout = true } }
-- what an op's operand names, by its kind & which operand it is
local WANT = {
	T = { "type" }, TF = { "type", "field" }, TT = { "type", "type" }, TN = { "type" }, TD = { "type", "data" }, TS = { "type" },
	TI = { "type" }, F = { "func" }, TG = { "tag" }, X = { "local" }, G = { "global" }, DL = { "data" }, H = { "type" },
	DA = { "data" }, DM = { "data" }, TB = { "table" }, TBB = { "table", "table" }, TBT = { "table", "type" }, TBE = { "table", "elem" },
	E = { "elem" }, TE = { "type", "elem" }, AS = { "layout" },
}
-- what the token at i should name, if the ones before say. For a field, also the type it's in
local function wanted(f, i)
	local a, b = f.toks[i - 1], f.toks[i - 2]
	local w = a and WANT[OPS[a.t] or ""]
	if w then return w[1] end
	w = b and WANT[OPS[b.t] or ""]
	if w and w[2] then return w[2], a.t end
	if a and (a.t == "catch" or a.t == "catch_ref") then return "tag" end
end

local MAKES = { ["ref.cast"] = true, ["struct.new"] = true, ["struct.new_default"] = true, ["array.new"] = true, ["array.new_default"] = true }
local chaintype
-- The type of the ref or *layout a let at token i gets, when the op before it says
local function lettype(f, i)
	i = i - 1
	if f.toks[i] and f.toks[i].t == "ref.as_non_null" then i = i - 1 end
	local a, b = f.toks[i], f.toks[i - 1]
	if not a or not b then return end
	if MAKES[b.t] then return "&" .. a.t:gsub("^[&?]", "") end
	if b.t == "as" then return a.t end
	local called = a.t:match("^([%a_][%w_]*)/")
	if called then
		local fn = find(f.path, called, { func = true })[1]
		return fn and fn.detail:match("^func [%w_]+:([&?*][%w_]+)")
	end
	if OPS[a.t] or not a.t:find("^[%a_][%w_.]*$") then return end
	local names = {}
	for n in a.t:gmatch("[^.]+") do names[#names + 1] = n end
	return (chaintype(f, names, a.l))
end

local function variable(f, name, l)
	local s = scoped(f, name, l, "local")
	if s and s.let and not s.ty then
		local i = s.let
		s.let = nil
		s.ty = lettype(f, i)
	end
	return s or find(f.path, name, VAR)[1] or find(f.path, name, { data = true })[1]
end

-- The type a.b has, for a chain of names
function chaintype(f, names, l)
	local s = variable(f, names[1], l)
	for k = 2, #names do
		local ty = s and s.ty and s.ty:match("^[&?*].+")
		s = ty and field(f.path, ty, names[k])
	end
	return s and s.ty and s.ty:match("^[&?*].+"), s
end

-- The symbols the token under byte column c of line l names, & the token
local function resolve(f, l, c)
	local i, tok
	for _, k in ipairs(f.byline[l] or {}) do
		local x = f.toks[k]
		if x.c <= c and c <= x.c + #x.t then i, tok = k, x end
	end
	if not tok then return {} end
	local s, off = tok.t, c - tok.c + 1
	local path = f.path
	if s:sub(1, 1) == '"' then
		local prev = f.toks[i - 1]
		if prev and prev.t == "include" then
			local to = s:sub(2, -2)
			to = normal(to:sub(1, 1) == "/" and to or dirof(path) .. to)
			if FILES[to] then return { { kind = "file", name = to, path = to, l = 1, c = 1, detail = to, doc = "" } }, tok end
		end
		return {}, tok
	end
	if s:sub(1, 1) == "'" then return {}, tok end
	-- @param anywhere in a token
	for at, name in s:gmatch("()@([%a_][%w_]*)") do
		if at <= off and off <= at + #name + 1 then
			local p = scoped(f, name, l, "param")
			return { p }, tok
		end
	end
	-- $label, or a list of them
	for at, name in s:gmatch("()(%$[^,]+)") do
		if at <= off and off <= at + #name then return { scoped(f, name, l, "label") }, tok end
	end
	local colon = s:match("^[%a_][%w_.]*():")
	local decl = f.declat[l .. ":" .. tok.c]
	if decl and not (colon and off > colon) then return { decl }, tok end
	local want, inside = wanted(f, i)
	if colon and off <= colon then s = s:sub(1, colon - 1)
	elseif colon then
		-- the type under the cursor, of maybe many
		for at, ty in s:gmatch("():([^:]*)") do
			if at < off then s, colon = ty, at end
		end
		off = off - colon
		want = "type"
	end
	local pre = s:match("^sub=")
	if pre then want = "type" end
	local to = s:match("^mem=()") or s:match("^table=()")
	if to then
		want = s:sub(1, to - 2) == "mem" and "memory" or "table"
		-- mem=to,from
		for at, name in s:sub(to):gmatch("()([^,]+)") do
			if to + at - 1 <= off and off <= to + at - 1 + #name then return find(path, name, { [want] = true }), tok end
		end
		return {}, tok
	end
	pre = pre or s:match("^:=") or s:match("^=")
	if pre then s, off = s:sub(#pre + 1), off - #pre end
	if s:find("^[&?]") then s, off, want = s:sub(2), off - 1, "type" end
	if s:find("^%*[%a_]") then s, off, want = s:sub(2), off - 1, "layout" end
	if want == "field" then return { field(path, inside, s) }, tok end
	if want == "local" then return { scoped(f, s, l, "local") }, tok end
	if want then return find(path, s, { [want] = true }), tok end
	local called = s:match("^([%a_][%w_]*)/")
	if called then return find(path, called, { func = true }), tok end
	local m = find(path, s, ANY[1])
	if #m > 0 then return m, tok end
	if OPS[s] or WORDS[s] then
		local detail = OPS[s] and s .. " " .. (OPERANDS[OPS[s]] or "") or s
		return { { kind = "op", name = s, detail = detail:gsub(" $", ""), doc = WORDS[s] or "" } }, tok
	end
	local v = scoped(f, s, l, "local")
	if v then return { v }, tok end
	for k = 2, #ANY do
		m = find(path, s, ANY[k])
		if #m > 0 then return m, tok end
	end
	if s:find(".", 2, true) and s:sub(1, 1) ~= "." then
		-- names up to the one under the cursor
		local names = {}
		for at, name in s:gmatch("()([^.]+)") do
			if at > off and #names > 0 then break end
			names[#names + 1] = name
		end
		local _, x = chaintype(f, names, l)
		return { x }, tok
	end
	return {}, tok
end

-- Positions. LSP counts lines from 0 & columns in UTF-16 units, unless the client takes bytes

local BYTES = false
local function units(s)
	if BYTES then return #s end
	local n = 0
	for k = 1, #s do
		local b = s:byte(k)
		if b < 0x80 or b >= 0xC0 then n = n + (b >= 0xF0 and 2 or 1) end
	end
	return n
end
local function tocol(f, l, c) return units((f.lines[l] or ""):sub(1, c - 1)) end
local function fromcol(f, l, col)
	local line = f.lines[l] or ""
	if BYTES or not line:find("[\x80-\xff]") then return math.min(col, #line) + 1 end
	local c = 1
	while c <= #line and units(line:sub(1, c)) <= col do c = c + 1 end
	return c
end
local function range(f, l, c, n)
	return { start = { line = l - 1, character = tocol(f, l, c) }, ["end"] = { line = l - 1, character = tocol(f, l, c + n) } }
end
local function namelen(s) return s.kind == "file" and 0 or #s.name end

-- Requests

local ROOT = os.getenv("PWD") or "."
local function short(path)
	return path:sub(1, #ROOT + 1) == ROOT .. "/" and path:sub(#ROOT + 2) or path
end
local function docof(params)
	local f = load(topath(params.textDocument.uri))
	if not f then return nil end
	if not params.position then return f end
	local l = params.position.line + 1
	return f, l, fromcol(f, l, params.position.character)
end

local REQ = {}

REQ["textDocument/hover"] = function(params)
	local f, l, c = docof(params)
	if not f then return NULL end
	local syms, tok = resolve(f, l, c)
	local s = syms[1]
	if not s then return NULL end
	local out = "```wa\n" .. s.detail .. "\n```"
	if s.doc ~= "" then out = out .. "\n\n```text\n" .. s.doc .. "\n```" end
	if s.path then out = out .. "\n\n" .. short(s.path) .. ":" .. s.l end
	if #syms > 1 then out = out .. " & " .. #syms - 1 .. " more" end
	return { contents = { kind = "markdown", value = out }, range = range(f, tok.l, tok.c, #tok.t) }
end

REQ["textDocument/definition"] = function(params)
	local f, l, c = docof(params)
	if not f then return NULL end
	local out = list()
	for _, s in ipairs(resolve(f, l, c)) do
		if s.path then out[#out + 1] = { uri = frompath(s.path), range = range(FILES[s.path], s.l, s.c, namelen(s)) } end
	end
	return #out > 0 and out or NULL
end

local DOCKIND = { macro = 12, func = 12, type = 23, layout = 23, global = 13, const = 14, data = 19, tag = 24, memory = 19, table = 18, elem = 18 }
REQ["textDocument/documentSymbol"] = function(params)
	local f = docof(params)
	local out = list()
	for _, s in ipairs(f and f.order or {}) do
		local sel = range(f, s.l, s.c, #s.name)
		local last = s.to or s.l
		out[#out + 1] = { name = s.name, kind = DOCKIND[s.kind], detail = #s.detail > 100 and s.detail:sub(1, 100) .. " .." or s.detail,
			range = { start = { line = s.l - 1, character = 0 }, ["end"] = { line = last - 1, character = tocol(f, last, #f.lines[last] + 1) } },
			selectionRange = sel }
	end
	return out
end

local COMPKIND = { macro = 15, func = 3, type = 22, layout = 22, global = 6, ["local"] = 6, param = 6, const = 21, data = 18, tag = 23, memory = 9, table = 9, elem = 9, field = 5, label = 18, op = 14 }
REQ["textDocument/completion"] = function(params)
	local f, l, c = docof(params)
	local items, seen = list(), {}
	if not f then return items end
	local head = f.lines[l] and f.lines[l]:sub(1, c - 1) or ""
	local probe = {}
	if scan(head, l, probe) then return items end -- in a comment
	local tok = probe[#probe]
	if not tok or tok.c + #tok.t < c then tok = { t = "", c = c } end
	if tok.t:find("^[\"']") then return items end
	-- the token being typed, as an index in f.toks
	local i = #f.toks + 1
	for k = 1, #f.byline do
		local first = f.byline[k][1]
		if k >= l and first then
			i = first
			break
		end
	end
	while f.toks[i] and f.toks[i].l == l and f.toks[i].c < tok.c do i = i + 1 end
	local want, inside = wanted(f, i)
	local word = tok.t
	local function offer(name, kind, detail)
		if seen[name] or not name:lower():find(word:lower(), 1, true) then return end
		seen[name] = true
		items[#items + 1] = { label = name, kind = COMPKIND[kind], detail = detail and #detail > 120 and detail:sub(1, 120) .. " .." or detail,
			textEdit = { range = range(f, l, c - #word, #word), newText = name } }
	end
	local function near(kind)
		for _, s in ipairs(f.scoped) do
			if s.kind == kind and s.from <= l and l <= s.to then offer(s.name, kind, s.detail) end
		end
	end
	local function visible(kinds)
		for _, files in ipairs(scope(f.path)) do
			for _, x in ipairs(files) do
				for _, s in ipairs(x.order) do
					if not kinds or kinds[s.kind] then offer(not kinds and s.call or s.name, s.kind, s.detail) end
				end
			end
		end
	end
	local done = { isIncomplete = true, items = items }
	if word:find("@[%w_]*$") then
		word = word:match("@([%w_]*)$")
		near("param")
		return done
	end
	if word:find("%$[^,]*$") then
		word = word:match("%$[^,]*$")
		near("label")
		return done
	end
	if word:find("^[%a_][%w_]*:") then want, word = "type", word:match("([^:]*)$") end
	if word:find("^sub=") then want, word = "type", word:match("=(.*)") end
	if word:find("^[&?]") then want, word = "type", word:sub(2) end
	if word:find("^%*[%a_]") then want, word = "layout", word:sub(2) end
	local sets = word:match("^:?=")
	if sets then
		word = word:sub(#sets + 1)
		near("local")
		if sets == "=" then visible(VAR) end
		return done
	end
	if want == "field" then
		for _, fd in ipairs(fieldsof(f.path, inside)) do offer(fd.name, "field", fd.detail) end
	elseif want == "local" then near("local")
	elseif want then visible { [want] = true }
	else
		local chain = word:match("^(.*)%.[^.]*$")
		if chain and chain ~= "" then
			local names = {}
			for name in chain:gmatch("[^.]+") do names[#names + 1] = name end
			local ty = names[1] and chaintype(f, names, l)
			if ty then
				word = word:match("[^.]*$")
				for _, fd in ipairs(fieldsof(f.path, ty)) do offer(fd.name, "field", fd.detail) end
				return done
			end
		end
		near("local")
		visible()
		for name, kind in pairs(OPS) do offer(name, "op", OPERANDS[kind]) end
		for name in pairs(WORDS) do offer(name, "op") end
	end
	return done
end

local function send(msg)
	msg.jsonrpc = "2.0"
	local s = encode(msg)
	io.stdout:write("Content-Length: ", #s, "\r\n\r\n", s)
	io.stdout:flush()
end

local OPEN = {}
local WATCH = false
REQ["initialize"] = function(params)
	if params.rootUri then ROOT = topath(params.rootUri)
	elseif params.rootPath then ROOT = normal(params.rootPath) end
	local caps = params.capabilities or {}
	for _, e in ipairs(caps.general and caps.general.positionEncodings or {}) do
		if e == "utf-8" then BYTES = true end
	end
	local w = caps.workspace and caps.workspace.didChangeWatchedFiles
	WATCH = w and w.dynamicRegistration
	loadops(ROOT)
	local p = io.popen("find " .. shq(ROOT) .. " \\( -name out -o -name .git -o -name node_modules \\) -prune -o -type f \\( -name '*.wa' -o -name '*.w0' \\) -print 2>/dev/null </dev/null")
	for path in p:lines() do load(normal(path)) end
	p:close()
	return {
		capabilities = {
			positionEncoding = BYTES and "utf-8" or "utf-16",
			textDocumentSync = { openClose = true, change = 1 },
			hoverProvider = true, definitionProvider = true, documentSymbolProvider = true,
			completionProvider = { triggerCharacters = list { ".", "$", "@", "&", "?", "=" } },
		},
		serverInfo = { name = "wawk-lsp" },
	}
end

local stopping = false
REQ["shutdown"] = function() stopping = true; return NULL end

local NOTE = {}
NOTE["initialized"] = function()
	if WATCH then
		send { id = "watch", method = "client/registerCapability", params = { registrations = list { {
			id = "watch", method = "workspace/didChangeWatchedFiles",
			registerOptions = { watchers = list { { globPattern = "**/*.{wa,w0}" } } } } } } }
	end
end
NOTE["textDocument/didOpen"] = function(params)
	local path = topath(params.textDocument.uri)
	OPEN[path] = true
	load(path, params.textDocument.text)
end
NOTE["textDocument/didChange"] = function(params)
	local last = params.contentChanges[#params.contentChanges]
	if last then load(topath(params.textDocument.uri), last.text) end
end
-- goes back to what's on disk
local function reload(path)
	FILES[path] = nil
	SCOPE = {}
	load(path)
end
NOTE["textDocument/didClose"] = function(params)
	local path = topath(params.textDocument.uri)
	OPEN[path] = nil
	reload(path)
end
NOTE["workspace/didChangeWatchedFiles"] = function(params)
	for _, ch in ipairs(params.changes) do
		local path = topath(ch.uri)
		if not OPEN[path] then reload(path) end
	end
end
NOTE["exit"] = function() os.exit(stopping and 0 or 1) end

local function serve()
	while true do
		local len
		while true do
			local line = io.read("L")
			if not line then return end
			line = line:gsub("\r?\n$", "")
			if line == "" then break end
			len = tonumber(line:match("^[Cc]ontent%-[Ll]ength:%s*(%d+)")) or len
		end
		local body = len and io.read(len)
		if not body or #body < len then return end
		local good, msg = pcall(decode, body)
		if not good or type(msg) ~= "table" then
			send { id = NULL, error = { code = -32700, message = "bad JSON" } }
		elseif msg.method then
			local fn = msg.id ~= nil and REQ[msg.method] or msg.id == nil and NOTE[msg.method]
			if fn then
				local ok, res = xpcall(fn, debug.traceback, msg.params or {})
				if not ok then io.stderr:write("lsp.lua: ", res, "\n") end
				if msg.id ~= nil then
					if ok then send { id = msg.id, result = res }
					else send { id = msg.id, error = { code = -32603, message = res } } end
				end
			elseif msg.id ~= nil then
				send { id = msg.id, error = { code = -32601, message = "no method " .. msg.method } }
			end
		end
	end
end

if arg[1] == "index" and arg[2] then
	local out = list()
	for k = 2, #arg do
		local f = load(normal(arg[k]))
		if not f then io.stderr:write("lsp.lua: can't read ", arg[k], "\n"); os.exit(1) end
		for _, s in ipairs(f.order) do
			out[#out + 1] = { kind = s.kind, name = s.name, file = s.path, line = s.l, sig = s.detail }
		end
	end
	print(encode(out))
elseif not arg[1] then serve()
else
	io.stderr:write("usage: lsp.lua | lsp.lua index FILE..\n")
	os.exit(2)
end
