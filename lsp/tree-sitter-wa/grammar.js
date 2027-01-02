// .wa & .w0, the layers' assembly. Code is a flat list of words, as in lsp.lua: what an op takes isn't checked.
// A declaration starts with a keyword in column 1, & goes on to the next one. src/scanner.c finds those

const NAME = /[A-Za-z_][A-Za-z0-9_]*/;
const TYPE =
  /[&?*][A-Za-z_][A-Za-z0-9_.]*|i8|i16|i32|i64|f32|f64|v128|void|(any|eq|i31|struct|array|func|extern|exn|null|nullextern|nullfunc|nullexn)ref/;

module.exports = grammar({
  name: "wa",

  externals: ($) => [$._decl],
  extras: ($) => [/[ \t\r\n]/, $.comment],
  word: ($) => $.identifier,
  // in x= y= only the = after y says it is a name, & no value
  conflicts: ($) => [[$.const]],

  rules: {
    source_file: ($) => repeat(seq($._decl, $._declaration)),

    comment: ($) => /#[^\n]*/,

    _declaration: ($) =>
      choice(
        $.type_declaration,
        $.layout_declaration,
        $.rec_declaration,
        $.func_declaration,
        $.import_declaration,
        $.global_declaration,
        $.string_declaration,
        $.const_declaration,
        $.when_declaration,
        $.data_declaration,
        $.ops_declaration,
        $.reserve_declaration,
        $.dataspan_declaration,
        $.tag_declaration,
        $.memory_declaration,
        $.table_declaration,
        $.elem_declaration,
        $.custom_declaration,
        $.export_declaration,
        $.start_declaration,
        $.include_declaration,
        $.header_declaration,
        $.object_declaration,
        $.macro_declaration,
      ),

    type_declaration: ($) =>
      seq(
        "type",
        field("name", $.identifier),
        choice(
          seq(
            "func",
            optional($.results),
            optional("open"),
            optional($.super),
            optional($.signature),
          ),
          seq(
            "struct",
            optional("open"),
            optional($.super),
            "{",
            repeat($.field),
            "}",
          ),
          seq(
            "array",
            optional("open"),
            optional($.super),
            optional("mut"),
            $.value_type,
          ),
        ),
      ),
    layout_declaration: ($) =>
      seq(
        "layout",
        field("name", $.identifier),
        optional($.results),
        "{",
        repeat(choice(alias($.param, $.field), $.number, $.expr)),
        "}",
      ),
    rec_declaration: ($) => seq("rec", "{", repeat($.type_declaration), "}"),
    super: ($) => /sub=[^ \t\r\n#]+/,
    field: ($) => seq(optional("mut"), $.param),

    // name:type, or block:type in code, which can have more than one, or a func type's name
    param: ($) =>
      token(prec(2, seq(NAME, repeat1(seq(":", choice(TYPE, NAME)))))),
    // what follows the name in name:type.., or in func name:type's name
    results: ($) => repeat1(token.immediate(seq(":", choice(TYPE, NAME)))),
    value_type: ($) => token(prec(2, TYPE)),
    signature: ($) =>
      prec.right(repeat1(prec(1, choice($.param, $.value_type)))),

    func_declaration: ($) =>
      seq(
        "func",
        field("name", $.identifier),
        optional($.results),
        optional($.signature),
        optional($.body),
      ),
    body: ($) => repeat1($._item),

    import_declaration: ($) =>
      seq(
        "import",
        choice(
          seq(
            "func",
            field("name", $.identifier),
            optional($.results),
            $.string,
            $.string,
            optional($.signature),
          ),
          seq(
            "global",
            field("name", $.identifier),
            $.results,
            $.string,
            $.string,
            optional("fixed"),
          ),
          seq(
            "memory",
            field("name", $.identifier),
            optional($.results),
            $.string,
            $.string,
            $._limits,
            optional("shared"),
          ),
          seq(
            "table",
            field("name", $.identifier),
            $.results,
            $.string,
            $.string,
            $._limits,
          ),
          seq(
            "tag",
            field("name", $.identifier),
            optional($.results),
            $.string,
            $.string,
            optional($.signature),
          ),
        ),
      ),

    global_declaration: ($) =>
      seq(
        "global",
        field("name", $.identifier),
        field("type", $.results),
        optional("fixed"),
        optional(seq("=", $.body)),
      ),
    string_declaration: ($) =>
      seq(
        "string",
        field("name", $.identifier),
        field("type", $.identifier),
        $.string,
      ),
    const_declaration: ($) =>
      seq(
        choice("const", "const?"),
        choice(repeat1($.const), seq(field("name", $.identifier), field("value", $._item))),
      ),
    // NAME=value, or NAME= for 1 more than the last
    const: ($) =>
      seq(field("name", $.identifier), token.immediate("="), optional(field("value", $._item))),
    // in code it is only words
    when_declaration: ($) => seq("when", $._value),
    data_declaration: ($) =>
      seq("data", field("name", $.identifier), repeat($._item)),
    ops_declaration: ($) =>
      seq("ops", field("name", $.identifier), repeat($._item)),
    reserve_declaration: ($) =>
      seq("reserve", field("name", $.identifier), field("size", $._value)),
    dataspan_declaration: ($) => seq("dataspan", $._value, $._value),
    tag_declaration: ($) =>
      seq(
        "tag",
        field("name", $.identifier),
        optional($.results),
        optional($.signature),
      ),
    _limits: ($) => seq($._value, optional($._value)),
    memory_declaration: ($) =>
      seq(
        "memory",
        field("name", $.identifier),
        optional($.results),
        $._limits,
        optional("shared"),
      ),
    table_declaration: ($) =>
      seq(
        "table",
        field("name", $.identifier),
        field("type", $.results),
        choice($.block, seq($._limits, optional(seq("=", $.body)))),
      ),
    // table=t & at=0 are words
    elem_declaration: ($) =>
      seq(
        "elem",
        field("name", $.identifier),
        field("type", $.results),
        $.body,
      ),
    custom_declaration: ($) =>
      seq("custom", field("name", $.string), repeat($._item)),
    export_declaration: ($) =>
      seq("export", field("name", $.identifier), optional($.string)),
    start_declaration: ($) => seq("start", field("name", $.identifier)),
    include_declaration: ($) => seq("include", field("path", $.string)),
    header_declaration: ($) =>
      seq(
        "header",
        field("name", $.identifier),
        "{",
        repeat($.identifier),
        "}",
      ),
    object_declaration: ($) => "object",
    macro_declaration: ($) =>
      seq(
        "macro",
        field("name", $.identifier),
        token.immediate("["),
        repeat(field("param", $.identifier)),
        "]",
        $.block,
      ),

    // Code
    block: ($) => seq("{", repeat($._item), "}"),
    _item: ($) =>
      choice(
        $.block,
        $.expr,
        $.param,
        $.value_type,
        $.string,
        $.char,
        $.number,
        $.label,
        $.macro_use,
        $.call,
        $.identifier,
        $.word,
      ),
    // NAME[args..], or @param[args..] in a macro
    macro_use: ($) =>
      seq(
        field("name", choice($.identifier, $.word)),
        token.immediate("["),
        repeat($._item),
        "]",
      ),
    // f/2
    call: ($) => token(prec(1, seq(NAME, /\/[0-9]+/))),
    _value: ($) => choice($.number, $.identifier, $.expr),
    // (N 8 +). offset=(N 8 +) is a word & one of these
    expr: ($) =>
      seq(
        "(",
        repeat(choice($.expr, $.char, $.number, $.identifier, $.word)),
        ")",
      ),

    string: ($) => token(prec(1, /"([^"\\\n]|\\.)*"/)),
    char: ($) => token(prec(1, /'([^'\\\n]|\\.)*'/)),
    number: ($) =>
      token(
        prec(
          1,
          /-?(0x[0-9a-fA-F_]+(\.[0-9a-fA-F_]*)?([pP][+-]?[0-9]+)?|[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?)/,
        ),
      ),
    label: ($) => /\$[^ \t\r\n#"()]+/,
    identifier: ($) => NAME,
    // anything else: ops with a dot, =x, x.f, offset=4, @param
    word: ($) => token(prec(-1, /[^ \t\r\n#"()\[\]]+/)),
  },
});
