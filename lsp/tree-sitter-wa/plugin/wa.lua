-- Lets maki's index read .wa & .w0
maki.api.set_slot("index.languages", function(prev, file)
	local specs, err = prev(file)
	specs = specs or { err }
	if file.ext == "wa" or file.ext == "w0" then
		local ok, adderr = maki.treesitter.language.add("wa")
		table.insert(specs, ok and require("wa.spec") or adderr)
	end
	return specs
end)
