-- What maki's index shows of a .wa file
return function(_U)
	return {
		version = 1,
		parser = "wa",
		import_separator = "/",
		query = [[
			(comment) @doc
			(include_declaration path: (_) @path) @import

			((import_declaration ["func" "global" "memory" "table" "tag"] @context name: (_) @name (results)? @context (signature)? @context)
				@definition.function (#set! prefix "import ") (#set! spaced "true"))
			((func_declaration name: (_) @name (results)? @context (signature)? @context) @definition.function (#set! spaced "true"))
			((macro_declaration name: (_) @name param: (_)* @context) @definition.macro (#set! spaced "true"))

			((type_declaration name: (_) @name "struct" @context (super)? @context)
				@definition.type (#set! spaced "true"))
			(type_declaration (field) @name @definition.field)
			((layout_declaration "layout" @context name: (_) @name) @definition.type (#set! spaced "true"))
			(layout_declaration (field) @name @definition.field)
			((type_declaration name: (_) @name ["array" "func"] @context (super)? @context
				(results)? @context (signature)? @context (value_type)? @context) @definition.type (#set! spaced "true"))
			((rec_declaration (type_declaration name: (_) @name) @definition.type (#set! spaced "true")))
			((tag_declaration "tag" @context name: (_) @name (signature)? @context) @definition.type (#set! spaced "true"))

			((const_declaration name: (_) @name value: (_) @context.short) @definition.constant (#set! spaced "true"))
			(const_declaration (const name: (_) @name value: (_)? @context.short) @definition.constant (#set! spaced "true"))
			((global_declaration "global" @context name: (_) @name type: (_) @context) @definition.constant (#set! spaced "true"))
			((string_declaration "string" @context name: (_) @name) @definition.constant (#set! spaced "true"))
			((ops_declaration "ops" @context name: (_) @name) @definition.constant (#set! spaced "true"))
			((data_declaration "data" @context name: (_) @name) @definition.constant (#set! spaced "true"))
			((reserve_declaration "reserve" @context name: (_) @name size: (_) @context) @definition.constant (#set! spaced "true"))
			((memory_declaration "memory" @context name: (_) @name) @definition.constant (#set! spaced "true"))
			((table_declaration "table" @context name: (_) @name type: (_) @context) @definition.constant (#set! spaced "true"))
			((elem_declaration "elem" @context name: (_) @name type: (_) @context) @definition.constant (#set! spaced "true"))
			((custom_declaration "custom" @context name: (_) @name) @definition.constant (#set! spaced "true"))
			((header_declaration "header" @context name: (_) @name) @definition.constant (#set! spaced "true"))
		]],
	}
end
