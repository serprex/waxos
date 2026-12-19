;; wa0: turns .wa source into wasm, as wawk's make.awk does, but knows only the parts of the language that wawk is
;; written in. It's there to build the first wawk, which then runs make.awk. See wawk's readme for the language.
;; Reads stdin, writes stdout. stdin is the main file, then each file it includes: a form feed, the name
;; as the include has it, a newline & the file.
;; Gives the same bytes as make.awk, less the name section. On an error it shows the word it stopped at, & traps.
;;
;; Each word of the source has one record, so words are compared by their address. A record has 64 bytes:
;;   0 text, 4 length, 8 next with the same hash, 12 the word a const stands for, 16 macro
;;   20 type, 24 func, 28 global, 32 local, 40 tag, 44 data: their number + 1. 36 the func the local is in
;;   48 1 if it has an address, at 52. 56 opcode, 60 kind, a char, see ops below. 61 1 if it was included
;;   strings use 44 for the data they're in as a strlit
(module
 (import "wasi_snapshot_preview1" "fd_read" (func $fd_read (param i32 i32 i32 i32) (result i32)))
 (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
 (memory (export "memory") 256)
 ;; memory. 0 to 64 is scratch
 ;;   0x100000 source      0x200000 text made here   0x300000 records   0x400000 hash table
 ;;   0x420000 words to read before the source       0x500000 the words after macros, 4 bytes each
 ;;   0x600000 fields: name, type, mut               0x680000 types: kind, super or -1, open, fields, how many, results
 ;;   0x6a0000 funcs: name, type, place of the code, fields of the params
 ;;   0x6c0000 globals: name, type, mut, place of the code or text, type of a string
 ;;   0x6d0000 imports: module, name, type           0x6e0000 exports: what, name
 ;;   0x6f0000 data: address or -1, bytes, length    0x710000 things to place: name, address, data or -1, length
 ;;   0x718000 types of locals                       0x720000 open blocks, see openb
 ;;   0x728000 a switch's cases: value, group        0x730000 macro args   0x734000 funcs ref.func names
 ;;   0x740000 macros      0x7c0000 a macro's output 0x800000 bytes of data
 ;;   0x900000 a func      0xa00000 all funcs        0xb00000 the output
 (global $src (mut i32) (i32.const 0x100000))
 (global $text (mut i32) (i32.const 0x200000))
 (global $rec (mut i32) (i32.const 0x300000))
 (global $ps (mut i32) (i32.const 0x420000))
 (global $nt (mut i32) (i32.const 0x500000)) ;; end of the words
 (global $p (mut i32) (i32.const 0x500000))  ;; the next one
 (global $fa (mut i32) (i32.const 0x600000))
 (global $ma (mut i32) (i32.const 0x740000))
 (global $dp (mut i32) (i32.const 0x800000))
 (global $o (mut i32) (i32.const 0x900000))  ;; where the next byte goes
 (global $here (mut i32) (i32.const 0))      ;; the last word read
 (global $nty (mut i32) (i32.const 0))
 (global $nf (mut i32) (i32.const 0))
 (global $ng (mut i32) (i32.const 0))
 (global $ni (mut i32) (i32.const 0))
 (global $nx (mut i32) (i32.const 0))
 (global $nd (mut i32) (i32.const 0))
 (global $np (mut i32) (i32.const 0))
 (global $nl (mut i32) (i32.const 0))
 (global $ntag (mut i32) (i32.const 0))
 (global $tagty (mut i32) (i32.const 0))
 (global $uniq (mut i32) (i32.const 0))
 (global $mem (mut i32) (i32.const 0))
 (global $memmin (mut i32) (i32.const 0))
 (global $start (mut i32) (i32.const 0))
 (global $span (mut i32) (i32.const 0))
 (global $hdr (mut i32) (i32.const 0))       ;; place of the header's first func in the words
 (global $hdrd (mut i32) (i32.const 0))      ;; its data for types, the next is for imports
 (global $hdrdone (mut i32) (i32.const 0))
 (global $incs (mut i32) (i32.const 64))     ;; places to go back to after an include, from 64 up
 (global $enc (mut i32) (i32.const 0))       ;; 0 when only stepping over code
 (global $fn (mut i32) (i32.const 0))        ;; counts funcs, so old locals aren't found
 (global $d (mut i32) (i32.const 0))         ;; the innermost open block, 0x720000 is the func's
 (global $swn (mut i32) (i32.const 0))       ;; the last switch: groups of cases, has default, least & most value, cases
 (global $swdef (mut i32) (i32.const 0))
 (global $swmin (mut i32) (i32.const 0))
 (global $swmax (mut i32) (i32.const 0))
 (global $swc (mut i32) (i32.const 0))

 ;; the words we look for, in the order of the data at 0x1000
 (global $w_open i32 (i32.const 0x300000))
 (global $w_close i32 (i32.const 0x300040))
 (global $w_arrow i32 (i32.const 0x300080))
 (global $w_eq i32 (i32.const 0x3000c0))
 (global $w_mut i32 (i32.const 0x300100))
 (global $w_sub i32 (i32.const 0x300140))
 (global $w_macro i32 (i32.const 0x300180))
 (global $w_include i32 (i32.const 0x3001c0))
 (global $w_const i32 (i32.const 0x300200))
 (global $w_enum i32 (i32.const 0x300240))
 (global $w_header i32 (i32.const 0x300280))
 (global $w_oneof i32 (i32.const 0x3002c0))
 (global $w_type i32 (i32.const 0x300300))
 (global $w_func i32 (i32.const 0x300340))
 (global $w_import i32 (i32.const 0x300380))
 (global $w_global i32 (i32.const 0x3003c0))
 (global $w_string i32 (i32.const 0x300400))
 (global $w_data i32 (i32.const 0x300440))
 (global $w_reserve i32 (i32.const 0x300480))
 (global $w_dataspan i32 (i32.const 0x3004c0))
 (global $w_tag i32 (i32.const 0x300500))
 (global $w_memory i32 (i32.const 0x300540))
 (global $w_export i32 (i32.const 0x300580))
 (global $w_start i32 (i32.const 0x3005c0))
 (global $w_struct i32 (i32.const 0x300600))
 (global $w_array i32 (i32.const 0x300640))
 (global $w_types i32 (i32.const 0x300680))
 (global $w_imports i32 (i32.const 0x3006c0))
 (global $w_count i32 (i32.const 0x300700))
 (global $w_under i32 (i32.const 0x300740))
 (global $w_i32eq i32 (i32.const 0x300780))
 (global $w_i32or i32 (i32.const 0x3007c0))
 (global $w_i32sub i32 (i32.const 0x300800))
 (global $w_i32ltu i32 (i32.const 0x300840))
 (global $w_i32shru i32 (i32.const 0x300880))
 (global $w_i32and i32 (i32.const 0x3008c0))
 (global $w_rt i32 (i32.const 0x300900))
 (data (i32.const 0x1000)
  "{ } -> = mut open macro include const enum header oneof type func import global string data reserve dataspan "
  "tag memory export start struct array _types _imports _count _ "
  "i32.eq i32.or i32.sub i32.lt_u i32.shr_u i32.and \22rt\22 \00")
 ;; =xxK gives the words after it opcodes from hex xx, & kind K. The kinds are what follows the op:
 ;;   - nothing, B block type, G tag, L label, b labels, F func, T type, Y catches, V types, X local, g global
 ;;   M offset= & align=, Z a zero, z 2 zeros, I i32, J i64, D f64, H heap type, P type & field, A 2 types, N type & number
 ;;   d type & data, C ref type, i n S: typeidx datalen strlit
 ;;   K a catch, r value types, p packed types, h heap types
 ;;   s c e E l t w o f O: switch case default end else then while do for local
 (data (i32.const 0x1200)
  "=00- unreachable nop =02B block loop if =05l else =08G throw =0cL br br_if =0eb br_table =0f- return =10F call "
  "=12F return_call =14T call_ref return_call_ref =1a- drop select =1cV select.t =1fY try_table "
  "=00K catch catch_ref catch_all catch_all_ref =20X local.get local.set local.tee =23g global.get global.set "
  "=28M i32.load i64.load f32.load f64.load i32.load8_s i32.load8_u i32.load16_s i32.load16_u "
  "i64.load8_s i64.load8_u i64.load16_s i64.load16_u i64.load32_s i64.load32_u "
  "i32.store i64.store f32.store f64.store i32.store8 i32.store16 i64.store8 i64.store16 i64.store32 "
  "=3fZ memory.size memory.grow =41I i32.const =42J i64.const =44D f64.const "
  "=45- i32.eqz i32.eq i32.ne i32.lt_s i32.lt_u i32.gt_s i32.gt_u i32.le_s i32.le_u i32.ge_s i32.ge_u "
  "i64.eqz i64.eq i64.ne i64.lt_s i64.lt_u i64.gt_s i64.gt_u i64.le_s i64.le_u i64.ge_s i64.ge_u "
  "=61- f64.eq f64.ne f64.lt f64.gt f64.le f64.ge "
  "i32.clz i32.ctz i32.popcnt i32.add i32.sub i32.mul i32.div_s i32.div_u i32.rem_s i32.rem_u "
  "i32.and i32.or i32.xor i32.shl i32.shr_s i32.shr_u i32.rotl i32.rotr "
  "i64.clz i64.ctz i64.popcnt i64.add i64.sub i64.mul i64.div_s i64.div_u i64.rem_s i64.rem_u "
  "i64.and i64.or i64.xor i64.shl i64.shr_s i64.shr_u i64.rotl i64.rotr "
  "=99- f64.abs f64.neg f64.ceil f64.floor f64.trunc f64.nearest f64.sqrt "
  "f64.add f64.sub f64.mul f64.div f64.min f64.max f64.copysign i32.wrap_i64 "
  "=aa- i32.trunc_f64_s i32.trunc_f64_u i64.extend_i32_s i64.extend_i32_u =b0- i64.trunc_f64_s i64.trunc_f64_u "
  "=b7- f64.convert_i32_s f64.convert_i32_u f64.convert_i64_s f64.convert_i64_u "
  "=bd- i64.reinterpret_f64 =bf- f64.reinterpret_i64 "
  "=d0H ref.null =d1- ref.is_null =d2F ref.func =d3- ref.eq ref.as_non_null "
  "=fb00T struct.new struct.new_default =fb02P struct.get struct.get_s struct.get_u struct.set "
  "=fb06T array.new array.new_default =fb08N array.new_fixed =fb09d array.new_data "
  "=fb0bT array.get array.get_s array.get_u array.set =fb0f- array.len =fb10T array.fill =fb11A array.copy "
  "=fb14C ref.test =fb16C ref.cast =fb1c- ref.i31 i31.get_s i31.get_u "
  "=fc02- i32.trunc_sat_f64_s i32.trunc_sat_f64_u =fc06- i64.trunc_sat_f64_s i64.trunc_sat_f64_u "
  "=fc0az memory.copy =fc0bZ memory.fill "
  "=fd00M v128.load =fd0f- i8x16.splat =fd23- i8x16.eq i8x16.ne =fd50- v128.or =fd64- i8x16.bitmask "
  "=00i typeidx =00n datalen =00S strlit "
  "=00s switch =00c case =00e default =00E end =00t then =00w while =00o do =00f for =00O local "
  "=69h exn array struct i31 eq any extern func none noextern nofunc noexn "
  "=69r exnref arrayref structref i31ref eqref anyref externref funcref nullref nullexternref nullfuncref nullexnref "
  "=7br v128 f64 f32 i64 i32 =77p i16 i8 \00")
 ;; how each load & store is aligned
 (data (i32.const 0x1100) "\02\03\02\03\00\00\01\01\00\00\01\01\02\02\02\03\02\03\00\01\00\01\02")

 ;; shows the last word, & traps
 (func $fail
  i32.const 0 global.get $here i32.load i32.store
  i32.const 4 global.get $here i32.load offset=4 i32.store
  i32.const 2 i32.const 0 i32.const 1 i32.const 8 call $fd_write drop
  unreachable)
 ;; traps if x is 0, else gives it less 1: what records have for a type or func
 (func $must (param $x i32) (result i32)
  local.get $x i32.eqz if call $fail end
  local.get $x i32.const 1 i32.sub)

 ;; writing

 (func $b (param $x i32)
  global.get $o local.get $x i32.store8
  global.get $o i32.const 1 i32.add global.set $o)
 (func $uleb (param $x i32)
  loop $l
   local.get $x i32.const 128 i32.ge_u
   if
    local.get $x i32.const 128 i32.or call $b
    local.get $x i32.const 7 i32.shr_u local.set $x
    br $l
   end
  end
  local.get $x call $b)
 (func $sleb (param $x i64) (local $c i32)
  loop $l
   local.get $x i32.wrap_i64 i32.const 127 i32.and local.set $c
   local.get $x i64.const 7 i64.shr_s local.set $x
   ;; done when the rest of x is all the byte's sign bit
   local.get $x i64.const 0 local.get $c i32.const 6 i32.shr_u i64.extend_i32_u i64.sub i64.ne
   if
    local.get $c i32.const 128 i32.or call $b
    br $l
   end
  end
  local.get $c call $b)
 ;; i32.const x
 (func $const (param $x i32)
  i32.const 0x41 call $b
  local.get $x i64.extend_i32_s call $sleb)
 ;; n bytes from a to b, which can overlap
 (func $copy (param $b i32) (param $a i32) (param $n i32) (local $i i32)
  local.get $b local.get $a i32.gt_u
  if
   loop $l
    local.get $n
    if
     local.get $n i32.const 1 i32.sub local.set $n
     local.get $b local.get $n i32.add local.get $a local.get $n i32.add i32.load8_u i32.store8
     br $l
    end
   end
   return
  end
  loop $l
   local.get $i local.get $n i32.lt_u
   if
    local.get $b local.get $i i32.add local.get $a local.get $i i32.add i32.load8_u i32.store8
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end)
 (func $puts (param $a i32) (param $n i32)
  global.get $o local.get $a local.get $n call $copy
  global.get $o local.get $n i32.add global.set $o)
 ;; puts the length of what was written since p before it
 (func $close (param $p i32) (local $n i32) (local $k i32)
  global.get $o local.get $p i32.sub local.set $n
  global.get $o local.set $k
  local.get $n call $uleb
  global.get $o local.get $k i32.sub local.set $k ;; the length's length
  i32.const 32 global.get $o local.get $k i32.sub local.get $k call $copy
  local.get $p local.get $k i32.add local.get $p local.get $n call $copy
  local.get $p i32.const 32 local.get $k call $copy)

 ;; words

 (func $first (param $t i32) (result i32)
  local.get $t i32.load i32.load8_u)
 (func $kind (param $t i32) (result i32)
  local.get $t i32.load8_u offset=60)
 ;; the record of the n bytes at a, made if there is none
 (func $intern (param $a i32) (param $n i32) (result i32) (local $h i32) (local $i i32) (local $r i32)
  loop $l
   local.get $h i32.const 31 i32.mul local.get $a local.get $i i32.add i32.load8_u i32.add local.set $h
   local.get $i i32.const 1 i32.add local.tee $i
   local.get $n i32.lt_u br_if $l
  end
  local.get $h i32.const 16383 i32.and i32.const 2 i32.shl i32.const 0x400000 i32.add local.tee $h
  i32.load local.set $r
  block $none
   loop $l
    local.get $r i32.eqz br_if $none
    block $no
     local.get $r i32.load offset=4 local.get $n i32.ne br_if $no
     i32.const 0 local.set $i
     loop $c
      local.get $r i32.load local.get $i i32.add i32.load8_u
      local.get $a local.get $i i32.add i32.load8_u
      i32.ne br_if $no
      local.get $i i32.const 1 i32.add local.tee $i
      local.get $n i32.lt_u br_if $c
     end
     local.get $r return
    end
    local.get $r i32.load offset=8 local.set $r
    br $l
   end
  end
  global.get $rec local.tee $r local.get $a i32.store
  local.get $r local.get $n i32.store offset=4
  local.get $r local.get $h i32.load i32.store offset=8
  local.get $h local.get $r i32.store
  local.get $r i32.const 64 i32.add global.set $rec
  local.get $r)
 ;; t without its first n chars
 (func $rest (param $t i32) (param $n i32) (result i32)
  local.get $t i32.load local.get $n i32.add
  local.get $t i32.load offset=4 local.get $n i32.sub
  call $intern)
 ;; adds n bytes to the text made here
 (func $say (param $a i32) (param $n i32)
  global.get $text local.get $a local.get $n call $copy
  global.get $text local.get $n i32.add global.set $text)
 (func $sayw (param $t i32)
  local.get $t i32.load local.get $t i32.load offset=4 call $say)
 (func $saynum (param $x i32)
  local.get $x i32.const 9 i32.gt_u
  if local.get $x i32.const 10 i32.div_u call $saynum end
  global.get $text local.get $x i32.const 10 i32.rem_u i32.const 48 i32.add i32.store8
  global.get $text i32.const 1 i32.add global.set $text)
 ;; the word made since text was at a
 (func $said (param $a i32) (result i32)
  local.get $a global.get $text local.get $a i32.sub call $intern)
 ;; the word for a number
 (func $int (param $x i32) (result i32) (local $a i32)
  global.get $text local.set $a
  local.get $x i32.const 0 i32.lt_s
  if
   global.get $text i32.const 45 i32.store8
   global.get $text i32.const 1 i32.add global.set $text
   i32.const 0 local.get $x i32.sub local.set $x
  end
  local.get $x call $saynum
  local.get $a call $said)
 (func $isalpha (param $c i32) (result i32)
  local.get $c i32.const 32 i32.or i32.const 97 i32.sub i32.const 26 i32.lt_u
  local.get $c i32.const 95 i32.eq i32.or)
 (func $isdigit (param $c i32) (result i32)
  local.get $c i32.const 48 i32.sub i32.const 10 i32.lt_u)
 ;; how far into t the char c is, or its length
 (func $find (param $t i32) (param $c i32) (result i32) (local $i i32)
  block $o
   loop $l
    local.get $i local.get $t i32.load offset=4 i32.ge_u br_if $o
    local.get $t i32.load local.get $i i32.add i32.load8_u local.get $c i32.eq br_if $o
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end
  local.get $i)
 (func $has (param $t i32) (param $c i32) (result i32)
  local.get $t local.get $c call $find local.get $t i32.load offset=4 i32.lt_u)
 ;; 1 for an int or 'c', 2 for a float, else 0
 (func $number (param $t i32) (result i32) (local $c i32)
  local.get $t call $first local.tee $c
  i32.const 39 i32.eq if i32.const 1 return end
  local.get $c i32.const 45 i32.eq
  if local.get $t i32.load i32.load8_u offset=1 local.set $c end
  local.get $c call $isdigit i32.eqz if i32.const 0 return end
  local.get $t i32.const 46 call $has if i32.const 2 return end
  local.get $t i32.const 120 call $has if i32.const 1 return end
  local.get $t i32.const 101 call $has i32.const 1 i32.add)
 (func $hex (param $c i32) (result i32)
  local.get $c i32.const 15 i32.and local.get $c i32.const 6 i32.shr_u i32.const 9 i32.mul i32.add)
 ;; writes the bytes of a string or 'c'
 (func $bytes (param $t i32) (local $a i32) (local $e i32) (local $c i32)
  local.get $t i32.load i32.const 1 i32.add local.tee $a
  local.get $t i32.load offset=4 i32.add i32.const 2 i32.sub local.set $e
  loop $l
   local.get $a local.get $e i32.lt_u
   if
    local.get $a i32.load8_u local.set $c
    local.get $a i32.const 1 i32.add local.set $a
    local.get $c i32.const 92 i32.eq
    if
     local.get $a i32.load8_u local.set $c
     local.get $a i32.const 1 i32.add local.set $a
     local.get $c i32.const 110 i32.eq if i32.const 10 local.set $c
     else local.get $c i32.const 116 i32.eq if i32.const 9 local.set $c
     else local.get $c i32.const 114 i32.eq if i32.const 13 local.set $c
     else local.get $c i32.const 48 i32.eq if i32.const 0 local.set $c
     else local.get $c i32.const 120 i32.eq
     if
      local.get $a i32.load8_u call $hex i32.const 4 i32.shl
      local.get $a i32.load8_u offset=1 call $hex i32.or local.set $c
      local.get $a i32.const 2 i32.add local.set $a
     end end end end end
    end
    local.get $c call $b
    br $l
   end
  end)
 ;; the value of an int
 (func $val (param $t i32) (result i64) (local $a i32) (local $e i32) (local $x i64) (local $base i64) (local $c i32)
  local.get $t call $number i32.const 1 i32.ne if call $fail end
  local.get $t i32.load local.tee $a local.get $t i32.load offset=4 i32.add local.set $e
  local.get $a i32.load8_u i32.const 39 i32.eq
  if ;; up to 4 bytes, the first is the lowest
   global.get $o i32.const 0 i32.store
   global.get $o local.set $a
   local.get $t call $bytes
   global.get $o i32.const 0 i32.store
   local.get $a global.set $o
   local.get $a i64.load32_s return
  end
  i64.const 10 local.set $base
  local.get $a i32.load8_u i32.const 45 i32.eq local.get $a i32.add local.set $a
  local.get $a i32.load8_u offset=1 i32.const 120 i32.eq
  if i64.const 16 local.set $base local.get $a i32.const 2 i32.add local.set $a end
  loop $l
   local.get $a i32.load8_u local.tee $c i32.const 95 i32.ne
   if local.get $x local.get $base i64.mul local.get $c call $hex i64.extend_i32_u i64.add local.set $x end
   local.get $a i32.const 1 i32.add local.tee $a
   local.get $e i32.lt_u br_if $l
  end
  local.get $t call $first i32.const 45 i32.eq
  if i64.const 0 local.get $x i64.sub local.set $x end
  local.get $x)
 (func $ival (param $t i32) (result i32)
  local.get $t call $val i32.wrap_i64)
 ;; writes a number's 8 bytes as an f64. Exact up to 15 digits & 10 to the 22
 (func $f64 (param $t i32) (local $a i32) (local $e i32) (local $c i32) (local $dot i32) (local $x i32) (local $y i32) (local $neg i32) (local $m i64) (local $f f64)
  local.get $t i32.load local.tee $a local.get $t i32.load offset=4 i32.add local.set $e
  block $done
   loop $l
    local.get $a local.get $e i32.ge_u br_if $done
    local.get $a i32.load8_u local.set $c
    local.get $a i32.const 1 i32.add local.set $a
    local.get $c i32.const 45 i32.eq br_if $l
    local.get $c i32.const 46 i32.eq if i32.const 1 local.set $dot br $l end
    local.get $c i32.const 101 i32.eq br_if $done
    local.get $m i64.const 10 i64.mul local.get $c i32.const 15 i32.and i64.extend_i32_u i64.add local.set $m
    local.get $x local.get $dot i32.sub local.set $x
    br $l
   end
  end
  local.get $a local.get $e i32.lt_u
  if ;; the exponent
   local.get $a i32.load8_u i32.const 45 i32.eq local.tee $neg local.get $a i32.add local.set $a
   loop $l
    local.get $y i32.const 10 i32.mul local.get $a i32.load8_u i32.const 15 i32.and i32.add local.set $y
    local.get $a i32.const 1 i32.add local.tee $a local.get $e i32.lt_u br_if $l
   end
   local.get $x i32.const 0 local.get $y i32.sub local.get $y local.get $neg select i32.add local.set $x
  end
  i64.const 1 f64.convert_i64_u local.set $f ;; 10 to the x or -x
  local.get $x i32.const 0 i32.lt_s local.tee $neg
  if i32.const 0 local.get $x i32.sub local.set $x end
  loop $l
   local.get $x
   if
    local.get $f i64.const 10 f64.convert_i64_u f64.mul local.set $f
    local.get $x i32.const 1 i32.sub local.set $x
    br $l
   end
  end
  local.get $m f64.convert_i64_u
  local.get $neg if (result f64) local.get $f else i64.const 1 f64.convert_i64_u end
  f64.div
  local.get $neg if (result f64) i64.const 1 f64.convert_i64_u else local.get $f end
  f64.mul local.set $f
  local.get $t call $first i32.const 45 i32.eq
  if local.get $f f64.neg local.set $f end
  global.get $o local.get $f f64.store
  global.get $o i32.const 8 i32.add global.set $o)

 ;; reads the next word of the source, 0 at the end of the main file
 (func $scan (result i32) (local $c i32) (local $a i32)
  loop $l
   global.get $src i32.load8_u local.set $c
   local.get $c i32.eqz local.get $c i32.const 12 i32.eq i32.or
   if ;; the end of a file
    global.get $incs i32.const 64 i32.eq if i32.const 0 return end
    global.get $incs i32.const 4 i32.sub global.set $incs
    global.get $incs i32.load global.set $src
    br $l
   end
   local.get $c i32.const 32 i32.le_u
   if global.get $src i32.const 1 i32.add global.set $src br $l end
   local.get $c i32.const 35 i32.eq
   if
    loop $k
     global.get $src i32.const 1 i32.add global.set $src
     global.get $src i32.load8_u i32.const 10 i32.ne br_if $k
    end
    br $l
   end
  end
  global.get $src local.set $a
  local.get $c i32.const 34 i32.eq local.get $c i32.const 39 i32.eq i32.or
  if
   loop $l
    global.get $src i32.const 1 i32.add global.set $src
    global.get $src i32.load8_u i32.const 92 i32.eq
    if global.get $src i32.const 1 i32.add global.set $src br $l end
    global.get $src i32.load8_u local.get $c i32.ne br_if $l
   end
   global.get $src i32.const 1 i32.add global.set $src
  else
   loop $l
    global.get $src i32.const 1 i32.add global.set $src
    global.get $src i32.load8_u local.tee $c i32.const 32 i32.gt_u
    local.get $c i32.const 34 i32.ne i32.and
    local.get $c i32.const 35 i32.ne i32.and br_if $l
   end
  end
  local.get $a global.get $src local.get $a i32.sub call $intern)
 ;; the next word before macros: what a macro left, else from the source
 (func $pop (result i32) (local $t i32)
  global.get $ps i32.const 0x420000 i32.gt_u
  if
   global.get $ps i32.const 4 i32.sub global.set $ps
   global.get $ps i32.load local.set $t
  else
   call $scan local.set $t
  end
  local.get $t if local.get $t global.set $here end
  local.get $t)
 (func $push (param $t i32)
  global.get $ps local.get $t i32.store
  global.get $ps i32.const 4 i32.add global.set $ps)
 ;; pushes the words from 0x7c0000 to e, so the first is read first
 (func $pushout (param $e i32)
  loop $l
   local.get $e i32.const 0x7c0000 i32.gt_u
   if
    local.get $e i32.const 4 i32.sub local.tee $e i32.load call $push
    br $l
   end
  end)
 (func $resolve (param $t i32) (result i32)
  local.get $t i32.load offset=12 local.get $t local.get $t i32.load offset=12 select)
 ;; adds a word for the passes after this
 (func $add (param $t i32)
  global.get $nt local.get $t i32.store
  global.get $nt i32.const 4 i32.add global.set $nt)
 (func $keep (param $t i32)
  global.get $ma local.get $t i32.store
  global.get $ma i32.const 4 i32.add global.set $ma)

 ;; include "file": goes on at the file, the first time
 (func $include (local $t i32) (local $a i32) (local $i i32) (local $n i32)
  call $pop local.tee $t i32.load8_u offset=61 if return end
  local.get $t i32.const 1 i32.store8 offset=61
  local.get $t i32.load offset=4 i32.const 2 i32.sub local.set $n
  i32.const 0x100000 local.set $a
  loop $l
   local.get $a i32.load8_u i32.eqz if call $fail end
   local.get $a i32.const 1 i32.add local.set $a
   local.get $a i32.const 1 i32.sub i32.load8_u i32.const 12 i32.ne br_if $l
   i32.const 0 local.set $i
   loop $c
    local.get $a local.get $i i32.add i32.load8_u
    local.get $t i32.load local.get $i i32.add i32.load8_u offset=1
    i32.ne br_if $l
    local.get $i i32.const 1 i32.add local.tee $i local.get $n i32.lt_u br_if $c
   end
   local.get $a local.get $n i32.add i32.load8_u i32.const 10 i32.ne br_if $l
  end
  global.get $incs global.get $src i32.store
  global.get $incs i32.const 4 i32.add global.set $incs
  local.get $a local.get $n i32.add global.set $src)
 ;; keeps the words up to the } that ends this
 (func $tobrace (local $t i32) (local $n i32)
  loop $l
   call $pop local.set $t
   local.get $t i32.eqz if call $fail end
   local.get $t global.get $w_open i32.eq local.get $n i32.add local.set $n
   local.get $t global.get $w_close i32.eq
   if
    local.get $n i32.eqz if return end
    local.get $n i32.const 1 i32.sub local.set $n
   end
   local.get $t call $keep
   br $l
  end)
 ;; macro NAME params.. { body }. Kept as: how many params, the end of the body, params, body
 (func $defmacro (local $t i32) (local $m i32)
  global.get $ma local.set $m
  call $pop local.get $m i32.store offset=16
  local.get $m i32.const 0 i32.store
  local.get $m i32.const 8 i32.add global.set $ma
  loop $l
   call $pop local.tee $t global.get $w_open i32.ne
   if
    local.get $t call $keep
    local.get $m local.get $m i32.load i32.const 1 i32.add i32.store
    br $l
   end
  end
  call $tobrace
  local.get $m global.get $ma i32.store offset=4)
 ;; the arg for param t: 0x730000 has 12 bytes for each, param, start & end of its words. The end is 0 when it's
 ;; not in braces, & start is the word
 (func $arg (param $t i32) (result i32) (local $a i32)
  i32.const 0x730000 local.set $a
  loop $l
   local.get $a i32.load i32.eqz if call $fail end
   local.get $a i32.load local.get $t i32.ne
   if local.get $a i32.const 12 i32.add local.set $a br $l end
  end
  local.get $a)
 ;; t with each @param in it replaced, & @@ by @ & a number
 (func $subst (param $t i32) (result i32) (local $s i32) (local $a i32) (local $e i32) (local $q i32) (local $c i32)
  global.get $text local.set $s
  local.get $t i32.load local.tee $a local.get $t i32.load offset=4 i32.add local.set $e
  loop $l
   local.get $a local.get $e i32.lt_u
   if
    local.get $a i32.load8_u i32.const 64 i32.ne
    if
     local.get $a i32.const 1 call $say
     local.get $a i32.const 1 i32.add local.set $a
     br $l
    end
    local.get $a i32.const 1 i32.add local.set $a
    local.get $a i32.load8_u i32.const 64 i32.eq
    if
     local.get $a i32.const 1 call $say
     global.get $uniq call $saynum
     local.get $a i32.const 1 i32.add local.set $a
     br $l
    end
    local.get $a local.set $q
    loop $n
     local.get $a i32.const 1 i32.add local.set $a
     local.get $a local.get $e i32.lt_u
     local.get $a i32.load8_u local.tee $c call $isalpha local.get $c call $isdigit i32.or i32.and br_if $n
    end
    local.get $q local.get $a local.get $q i32.sub call $intern call $arg local.tee $q
    i32.load offset=8 if call $fail end
    local.get $q i32.load offset=4 call $sayw
    br $l
   end
  end
  local.get $s call $said)
 ;; reads the args of macro m & puts its body where words are read from
 (func $callmacro (param $m i32) (local $i i32) (local $n i32) (local $a i32) (local $t i32) (local $out i32) (local $top i32)
  global.get $ma local.set $top
  local.get $m i32.load local.set $n
  i32.const 0x730000 local.set $a
  loop $l
   local.get $i local.get $n i32.lt_u
   if
    local.get $a local.get $m local.get $i i32.const 2 i32.shl i32.add i32.load offset=8 i32.store
    local.get $a i32.const 0 i32.store offset=8
    call $pop local.tee $t global.get $w_open i32.eq
    if
     local.get $a global.get $ma i32.store offset=4
     call $tobrace
     local.get $a global.get $ma i32.store offset=8
    else
     local.get $a local.get $t i32.store offset=4
    end
    local.get $a i32.const 12 i32.add local.set $a
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end
  local.get $a i32.const 0 i32.store
  global.get $uniq i32.const 1 i32.add global.set $uniq
  i32.const 0x7c0000 local.set $out
  local.get $m local.get $n i32.const 2 i32.shl i32.add i32.const 8 i32.add local.set $i
  block $done
   loop $l
    local.get $i local.get $m i32.load offset=4 i32.ge_u br_if $done
    local.get $i i32.load local.set $t
    local.get $i i32.const 4 i32.add local.set $i
    local.get $t i32.const 64 call $has
    if
     block $one
      ;; just @param, & its arg was in braces
      local.get $t call $first i32.const 64 i32.ne br_if $one
      local.get $t i32.load i32.load8_u offset=1 i32.const 64 i32.eq br_if $one
      i32.const 0x730000 local.set $a
      local.get $t i32.const 1 call $rest local.set $t
      loop $f
       local.get $a i32.load local.get $t i32.ne
       if
        local.get $a i32.load
        if local.get $a i32.const 12 i32.add local.set $a br $f end
        ;; not a param by itself, as @a.b
        local.get $i i32.const 4 i32.sub i32.load local.set $t
        br $one
       end
      end
      local.get $a i32.load offset=8 i32.eqz
      if
       local.get $out local.get $a i32.load offset=4 i32.store
       local.get $out i32.const 4 i32.add local.set $out
       br $l
      end
      local.get $out local.get $a i32.load offset=4 local.get $a i32.load offset=8 local.get $a i32.load offset=4 i32.sub call $copy
      local.get $out local.get $a i32.load offset=8 i32.add local.get $a i32.load offset=4 i32.sub local.set $out
      br $l
     end
     local.get $t call $subst local.set $t
    end
    local.get $out local.get $t i32.store
    local.get $out i32.const 4 i32.add local.set $out
    br $l
   end
  end
  local.get $top global.set $ma
  local.get $out call $pushout)
 ;; adds a word to what $pushout pushes
 (func $out (param $t i32) (local $n i32)
  i32.const 12 i32.load local.tee $n local.get $t i32.store
  i32.const 12 local.get $n i32.const 4 i32.add i32.store)
 ;; oneof v { A B .. }, done just as make.awk does. The consts are kept as macros are, for a while
 (func $oneof (local $v i32) (local $t i32) (local $top i32) (local $a i32) (local $x i32) (local $n i32) (local $lo i32) (local $hi i32) (local $mask i32)
  i32.const 12 i32.const 0x7c0000 i32.store
  global.get $ma local.set $top
  call $pop local.set $v
  call $pop drop
  loop $l
   call $pop local.tee $t global.get $w_close i32.ne
   if
    local.get $t call $resolve call $ival local.set $x
    local.get $top local.set $a
    loop $s ;; skip those seen before
     local.get $a global.get $ma i32.lt_u
     if
      local.get $a i32.load local.get $x i32.eq br_if $l
      local.get $a i32.const 4 i32.add local.set $a
      br $s
     end
    end
    local.get $n i32.eqz local.get $x local.get $lo i32.lt_s i32.or if local.get $x local.set $lo end
    local.get $n i32.eqz local.get $x local.get $hi i32.gt_s i32.or if local.get $x local.set $hi end
    local.get $n i32.const 1 i32.add local.set $n
    local.get $x call $keep
    br $l
   end
  end
  local.get $top local.set $a
  local.get $n i32.const 3 i32.lt_u local.get $hi local.get $lo i32.sub i32.const 32 i32.ge_s i32.or
  if
   loop $l
    local.get $v call $out
    local.get $a i32.load call $int call $out
    global.get $w_i32eq call $out
    local.get $a local.get $top i32.ne if global.get $w_i32or call $out end
    local.get $a i32.const 4 i32.add local.tee $a
    global.get $ma i32.lt_u br_if $l
   end
  else
   loop $l
    local.get $mask i32.const 1 local.get $a i32.load local.get $lo i32.sub i32.shl i32.or local.set $mask
    local.get $a i32.const 4 i32.add local.tee $a
    global.get $ma i32.lt_u br_if $l
   end
   local.get $v call $out
   local.get $lo if local.get $lo call $int call $out global.get $w_i32sub call $out end
   local.get $hi local.get $lo i32.sub i32.const 1 i32.add call $int call $out
   global.get $w_i32ltu call $out
   local.get $mask call $int call $out
   local.get $v call $out
   local.get $lo if local.get $lo call $int call $out global.get $w_i32sub call $out end
   global.get $w_i32shru call $out
   global.get $w_i32and call $out
  end
  local.get $top global.set $ma
  i32.const 12 i32.load call $pushout)
 (func $doenum (local $t i32) (local $v i32)
  call $pop local.tee $t global.get $w_open i32.ne
  if local.get $t call $resolve call $ival local.set $v call $pop drop end
  loop $l
   call $pop local.tee $t global.get $w_close i32.ne
   if
    local.get $t local.get $v call $int i32.store offset=12
    local.get $v i32.const 1 i32.add local.set $v
    br $l
   end
  end)
 ;; the word a & b make together
 (func $cat (param $a i32) (param $b i32) (result i32) (local $s i32)
  global.get $text local.set $s
  local.get $a call $sayw local.get $b call $sayw
  local.get $s call $said)
 ;; header NAME { f1 f2 .. }: the words stay, & NAME_f1 .. & NAME_count are consts
 (func $defheader (local $name i32) (local $t i32) (local $n i32)
  global.get $w_header call $add
  call $pop local.tee $name call $add
  call $pop drop
  loop $l
   call $pop local.tee $t call $add
   local.get $t global.get $w_close i32.ne
   if
    local.get $name global.get $w_under call $cat local.get $t call $cat
    local.get $n call $int i32.store offset=12
    local.get $n i32.const 1 i32.add local.set $n
    br $l
   end
  end
  local.get $name global.get $w_count call $cat local.get $n call $int i32.store offset=12)
 ;; does macros, include, const, enum & oneof, & adds what's left
 (func $expand (local $t i32)
  loop $l
   call $pop local.tee $t i32.eqz if return end
   local.get $t global.get $w_macro i32.eq if call $defmacro br $l end
   local.get $t global.get $w_include i32.eq if call $include br $l end
   local.get $t global.get $w_const i32.eq
   if call $pop call $pop call $resolve i32.store offset=12 br $l end
   local.get $t global.get $w_enum i32.eq if call $doenum br $l end
   local.get $t global.get $w_header i32.eq if call $defheader br $l end
   local.get $t global.get $w_oneof i32.eq if call $oneof br $l end
   local.get $t i32.load offset=16 if local.get $t i32.load offset=16 call $callmacro br $l end
   local.get $t call $resolve call $add
   br $l
  end)

 ;; reading the words that are left

 (func $tk (result i32)
  global.get $p global.get $nt i32.ge_u if call $fail end
  global.get $p i32.load global.set $here
  global.get $p i32.const 4 i32.add global.set $p
  global.get $here)
 ;; the next word, which stays. Past the end it's one with no meaning
 (func $peek (result i32)
  global.get $p i32.load global.get $w_close global.get $p global.get $nt i32.lt_u select)
 ;; reads the next word if it's t. Gives 1 if so
 (func $take (param $t i32) (result i32)
  call $peek local.get $t i32.eq
  if global.get $p i32.const 4 i32.add global.set $p i32.const 1 return end
  i32.const 0)
 (func $isvt (param $t i32) (result i32)
  local.get $t call $kind i32.const 114 i32.eq
  local.get $t call $first local.tee $t i32.const 38 i32.eq i32.or ;; & or ?
  local.get $t i32.const 63 i32.eq i32.or)
 (func $tyidx (param $t i32) (result i32)
  local.get $t i32.load offset=20 call $must)
 (func $heap (param $t i32)
  local.get $t call $kind i32.const 104 i32.eq
  if local.get $t i32.load offset=56 call $b return end
  local.get $t call $tyidx i64.extend_i32_u call $sleb)
 ;; writes a value or packed type
 (func $vt (param $t i32) (local $h i32) (local $k i32)
  local.get $t call $kind local.tee $k i32.const 114 i32.eq local.get $k i32.const 112 i32.eq i32.or
  if local.get $t i32.load offset=56 call $b return end
  local.get $t i32.const 1 call $rest local.set $h
  local.get $t call $first i32.const 63 i32.eq
  if
   ;; ? & a heap type has a byte for both
   local.get $h call $kind i32.const 104 i32.ne if i32.const 0x63 call $b end
  else
   i32.const 0x64 call $b
  end
  local.get $h call $heap)
 ;; where the : of name:type is in t, 0 when it's something else
 (func $colon (param $t i32) (result i32) (local $n i32)
  local.get $t call $first call $isalpha i32.eqz if i32.const 0 return end
  local.get $t i32.const 58 call $find local.tee $n
  i32.const 0 local.get $n local.get $t i32.load offset=4 i32.lt_u select)
 ;; a new field, as types, params & results have
 (func $field (param $name i32) (param $t i32) (param $mut i32)
  global.get $fa local.get $name i32.store
  global.get $fa local.get $t i32.store offset=4
  global.get $fa local.get $mut i32.store offset=8
  global.get $fa i32.const 12 i32.add global.set $fa)
 (func $tyaddr (param $k i32) (result i32)
  local.get $k i32.const 24 i32.mul i32.const 0x680000 i32.add)
 (func $newtype (param $kind i32) (param $f i32) (param $n i32) (param $nr i32) (result i32) (local $a i32)
  global.get $nty call $tyaddr local.tee $a local.get $kind i32.store
  local.get $a i32.const -1 i32.store offset=4
  local.get $a local.get $f i32.store offset=12
  local.get $a local.get $n i32.store offset=16
  local.get $a local.get $nr i32.store offset=20
  global.get $nty i32.const 1 i32.add global.set $nty
  global.get $nty i32.const 1 i32.sub)
 ;; the func type with n params & nr results from field f on. Equal ones are the same type
 (func $functype (param $f i32) (param $n i32) (param $nr i32) (result i32) (local $k i32) (local $a i32) (local $i i32)
  block $none
   loop $l
    local.get $k global.get $nty i32.ge_u br_if $none
    block $no
     local.get $k call $tyaddr local.tee $a i32.load global.get $w_func i32.ne br_if $no
     local.get $a i32.load offset=16 local.get $n i32.ne br_if $no
     local.get $a i32.load offset=20 local.get $nr i32.ne br_if $no
     local.get $a i32.load offset=12 local.set $a
     i32.const 0 local.set $i
     loop $c
      local.get $i local.get $n local.get $nr i32.add i32.const 12 i32.mul i32.lt_u
      if
       local.get $a local.get $i i32.add i32.load offset=4
       local.get $f local.get $i i32.add i32.load offset=4 i32.ne br_if $no
       local.get $i i32.const 12 i32.add local.set $i
       br $c
      end
     end
     local.get $k return
    end
    local.get $k i32.const 1 i32.add local.set $k
    br $l
   end
  end
  global.get $w_func local.get $f local.get $n local.get $nr call $newtype)
 ;; types up to something else, as fields. Gives how many
 (func $types (result i32) (local $n i32)
  loop $l
   call $peek call $isvt
   if
    i32.const 0 call $tk i32.const 0 call $field
    local.get $n i32.const 1 i32.add local.set $n
    br $l
   end
  end
  local.get $n)
 ;; params -> results. The params' fields start where fa was
 (func $sig (result i32) (local $f i32) (local $n i32) (local $t i32) (local $c i32)
  global.get $fa local.set $f
  loop $l
   call $peek local.tee $t call $colon local.tee $c
   if
    local.get $t i32.load local.get $c call $intern
    local.get $t local.get $c i32.const 1 i32.add call $rest
    i32.const 0 call $field
   else
    local.get $t call $isvt i32.eqz if
     local.get $f local.get $n
     global.get $w_arrow call $take if (result i32) call $types else i32.const 0 end
     call $functype return
    end
    i32.const 0 local.get $t i32.const 0 call $field
   end
   global.get $p i32.const 4 i32.add global.set $p
   local.get $n i32.const 1 i32.add local.set $n
   br $l
  end
  unreachable)

 ;; declarations

 (func $decltype (local $name i32) (local $kind i32) (local $open i32) (local $sup i32) (local $f i32) (local $n i32) (local $t i32) (local $c i32) (local $mut i32)
  call $tk local.set $name
  call $tk local.tee $kind global.get $w_func i32.eq
  if local.get $name call $sig i32.const 1 i32.add i32.store offset=20 return end
  i32.const -1 local.set $sup
  global.get $fa local.set $f
  loop $l
   global.get $w_sub call $take if i32.const 1 local.set $open br $l end
   call $peek i32.const 61 call $has
   if ;; sub=SUPER. It starts with the super's fields
    call $tk i32.const 4 call $rest call $tyidx local.tee $sup
    call $tyaddr local.set $t
    local.get $t i32.load offset=16 local.set $n
    global.get $fa local.get $t i32.load offset=12 local.get $n i32.const 12 i32.mul call $copy
    global.get $fa local.get $n i32.const 12 i32.mul i32.add global.set $fa
    br $l
   end
  end
  local.get $kind global.get $w_array i32.eq
  if
   global.get $w_mut call $take local.set $mut
   i32.const 0 call $tk local.get $mut call $field
   i32.const 1 local.set $n
  else
   call $tk drop
   loop $l
    global.get $w_close call $take i32.eqz
    if
     global.get $w_mut call $take local.set $mut
     call $tk local.tee $t call $colon local.tee $c i32.eqz if call $fail end
     local.get $t i32.load local.get $c call $intern
     local.get $t local.get $c i32.const 1 i32.add call $rest
     local.get $mut call $field
     local.get $n i32.const 1 i32.add local.set $n
     br $l
    end
   end
  end
  local.get $kind local.get $f local.get $n i32.const 0 call $newtype local.set $t
  local.get $name local.get $t i32.const 1 i32.add i32.store offset=20
  local.get $t call $tyaddr local.tee $t local.get $sup i32.store offset=4
  local.get $t local.get $open i32.store offset=8)
 (func $skipbody
  i32.const 0x900000 global.set $o
  i32.const 0 global.set $enc
  call $body)
 (func $declfunc (local $name i32) (local $a i32)
  call $tk local.set $name
  global.get $nf i32.const 4 i32.shl i32.const 0x6a0000 i32.add local.set $a
  global.get $nf i32.const 1 i32.add global.set $nf
  local.get $a local.get $name i32.store
  local.get $a global.get $fa i32.store offset=12
  local.get $a call $sig i32.store offset=4
  local.get $a global.get $p i32.store offset=8
  call $skipbody)
 ;; only funcs
 (func $declimport (local $a i32)
  call $tk global.get $w_func i32.ne if call $fail end
  global.get $ni i32.const 12 i32.mul i32.const 0x6d0000 i32.add local.set $a
  global.get $ni i32.const 1 i32.add global.set $ni
  call $tk global.get $ni i32.store offset=24
  local.get $a call $tk i32.store
  local.get $a call $tk i32.store offset=4
  local.get $a call $sig i32.store offset=8)
 (func $newglobal (param $name i32) (result i32)
  global.get $ng i32.const 1 i32.add global.set $ng
  local.get $name global.get $ng i32.store offset=28
  global.get $ng i32.const 20 i32.mul i32.const 0x6bffec i32.add)
 (func $declglobal (local $a i32)
  call $tk call $newglobal local.set $a
  local.get $a global.get $w_mut call $take i32.store offset=8
  local.get $a call $tk i32.store offset=4
  global.get $w_eq call $take
  if
   local.get $a global.get $p i32.store offset=12
   call $skipbody
  end)
 (func $declstring (local $a i32) (local $t i32) (local $s i32)
  call $tk call $newglobal local.set $a
  local.get $a call $tk local.tee $t i32.store offset=16
  global.get $text local.set $s
  i32.const 16 i32.const 38 i32.store8
  i32.const 16 i32.const 1 call $say ;; &
  local.get $t call $sayw
  local.get $a local.get $s call $said i32.store offset=4
  local.get $a call $tk i32.store offset=12)
 ;; new data with bytes from a to dp. Gives its index
 (func $newdata (param $a i32) (result i32) (local $s i32)
  global.get $nd i32.const 12 i32.mul i32.const 0x6f0000 i32.add local.tee $s i32.const -1 i32.store
  local.get $s local.get $a i32.store offset=4
  local.get $s global.get $dp local.get $a i32.sub i32.store offset=8
  global.get $nd i32.const 1 i32.add global.set $nd
  global.get $nd i32.const 1 i32.sub)
 (func $addplace (param $name i32) (param $at i32) (param $d i32) (param $n i32) (local $a i32)
  global.get $np i32.const 4 i32.shl i32.const 0x710000 i32.add local.tee $a local.get $name i32.store
  local.get $a local.get $at i32.store offset=4
  local.get $a local.get $d i32.store offset=8
  local.get $a local.get $n i32.store offset=12
  global.get $np i32.const 1 i32.add global.set $np)
 (func $decldata (local $name i32) (local $at i32) (local $a i32) (local $t i32) (local $i i32)
  call $tk local.set $name
  i32.const -1 local.set $at
  call $peek local.tee $t call $first i32.const 97 i32.eq local.get $t i32.const 61 call $has i32.and
  if call $tk i32.const 3 call $rest call $ival local.set $at end ;; at=
  global.get $dp local.tee $a global.set $o
  loop $l
   call $peek local.tee $t call $first i32.const 34 i32.eq
   if call $tk call $bytes br $l end
   local.get $t call $number
   if call $tk call $ival call $b br $l end
  end
  global.get $o global.set $dp
  local.get $a call $newdata local.set $i
  local.get $name local.get $i i32.const 1 i32.add i32.store offset=44
  local.get $name local.get $at local.get $i global.get $dp local.get $a i32.sub call $addplace)
 (func $newexport (param $what i32) (param $name i32) (local $a i32)
  global.get $nx i32.const 3 i32.shl i32.const 0x6e0000 i32.add local.tee $a local.get $what i32.store
  local.get $a local.get $name i32.store offset=4
  global.get $nx i32.const 1 i32.add global.set $nx)
 (func $declheader (local $name i32) (local $t i32)
  call $tk local.set $name
  global.get $p global.set $hdr
  global.get $nd global.set $hdrd
  local.get $name global.get $w_types call $cat
  global.get $dp call $newdata i32.const 1 i32.add i32.store offset=44
  local.get $name global.get $w_imports call $cat
  global.get $dp call $newdata i32.const 1 i32.add i32.store offset=44
  loop $l
   call $tk local.tee $t global.get $w_close i32.ne
   if local.get $t local.get $t call $newexport br $l end
  end)
 (func $declare (local $t i32)
  loop $l
   global.get $p global.get $nt i32.ge_u if return end
   call $tk local.set $t
   local.get $t global.get $w_type i32.eq if call $decltype br $l end
   local.get $t global.get $w_func i32.eq if call $declfunc br $l end
   local.get $t global.get $w_import i32.eq if call $declimport br $l end
   local.get $t global.get $w_global i32.eq if call $declglobal br $l end
   local.get $t global.get $w_string i32.eq if call $declstring br $l end
   local.get $t global.get $w_data i32.eq if call $decldata br $l end
   local.get $t global.get $w_reserve i32.eq
   if call $tk i32.const -1 i32.const -1 call $tk call $ival call $addplace br $l end
   local.get $t global.get $w_dataspan i32.eq
   if call $tk call $ival global.set $span call $tk drop br $l end
   local.get $t global.get $w_tag i32.eq
   if ;; one is enough
    global.get $ntag if call $fail end
    call $tk i32.const 1 i32.store offset=40
    call $sig global.set $tagty
    i32.const 1 global.set $ntag
    br $l
   end
   local.get $t global.get $w_memory i32.eq
   if call $tk global.set $mem call $tk call $ival global.set $memmin br $l end
   local.get $t global.get $w_export i32.eq
   if
    call $tk local.tee $t
    call $peek call $first i32.const 34 i32.eq if (result i32) call $tk else local.get $t end
    call $newexport
    br $l
   end
   local.get $t global.get $w_start i32.eq if call $tk global.set $start br $l end
   local.get $t global.get $w_header i32.eq if call $declheader br $l end
   call $fail
  end)
 ;; numbers funcs, after the imports, & gives data & reserves their addresses
 (func $place (local $i i32) (local $a i32) (local $at i32) (local $n i32)
  loop $l
   local.get $i global.get $nf i32.lt_u
   if
    local.get $i i32.const 4 i32.shl i32.load offset=0x6a0000
    local.get $i global.get $ni i32.add i32.const 1 i32.add i32.store offset=24
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end
  i32.const 0 local.set $i
  global.get $span local.set $at
  loop $l
   local.get $i global.get $np i32.lt_u
   if
    local.get $i i32.const 4 i32.shl i32.const 0x710000 i32.add local.set $a
    local.get $a i32.load offset=4 i32.const 0 i32.lt_s
    if
     global.get $span i32.eqz if call $fail end
     local.get $a i32.load offset=8 i32.const 0 i32.lt_s
     if local.get $at i32.const 7 i32.add i32.const -8 i32.and local.set $at end
     local.get $a local.get $at i32.store offset=4
     local.get $at local.get $a i32.load offset=12 i32.add local.set $at
    end
    local.get $a i32.load i32.const 1 i32.store offset=48
    local.get $a i32.load local.get $a i32.load offset=4 i32.store offset=52
    local.get $a i32.load offset=8 local.tee $n i32.const 0 i32.ge_s
    if
     local.get $n i32.const 12 i32.mul local.get $a i32.load offset=4 i32.store offset=0x6f0000
    end
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end)

 ;; code. Open blocks have 20 bytes: label, 1 if past its else, kind, a for's counter & label. The kinds are
 ;; t then, w while before its do, l a loop after it, d the if in it, s switch, c its cases, v the one with its value,
 ;; f for before its do, o the if in it, y the block in that for a label, & 0 for others

 (func $openb (param $label i32) (param $kind i32)
  global.get $d i32.const 20 i32.add global.set $d
  global.get $d local.get $label i32.store
  global.get $d i32.const 0 i32.store offset=4
  global.get $d local.get $kind i32.store offset=8)
 (func $closeb
  global.get $d i32.const 20 i32.sub global.set $d)
 (func $inside (param $kind i32) (result i32)
  global.get $d i32.load offset=8 local.get $kind i32.eq)
 ;; a $label if there's one, else 0
 (func $optlabel (result i32)
  call $peek call $first i32.const 36 i32.eq if (result i32) call $tk else i32.const 0 end)
 ;; writes how many blocks out label t is
 (func $label (param $t i32) (local $a i32)
  global.get $enc i32.eqz if return end
  local.get $t call $number if local.get $t call $ival call $uleb return end
  global.get $d local.set $a
  loop $l
   local.get $a i32.const 0x720000 i32.eq if call $fail end
   local.get $a i32.load local.get $t i32.ne
   if local.get $a i32.const 20 i32.sub local.set $a br $l end
  end
  global.get $d local.get $a i32.sub i32.const 20 i32.div_u call $uleb)
 (func $blocktype (local $f i32) (local $n i32)
  call $peek i32.const 61 call $has
  if
   call $peek call $first i32.const 116 i32.eq
   if ;; type=NAME
    call $tk i32.const 5 call $rest call $tyidx i64.extend_i32_u call $sleb
    return
   end
  end
  global.get $w_arrow call $take
  if
   global.get $fa local.set $f
   call $types local.tee $n i32.const 1 i32.eq
   if global.get $enc if local.get $f i32.load offset=4 call $vt end return end
   local.get $n
   if
    global.get $enc if local.get $f i32.const 0 local.get $n call $functype i64.extend_i32_u call $sleb end
    return
   end
  end
  i32.const 0x40 call $b)
 (func $islocal (param $t i32) (result i32)
  local.get $t i32.load offset=32 i32.const 0 i32.ne
  local.get $t i32.load offset=36 global.get $fn i32.eq i32.and)
 (func $addlocal (param $name i32) (param $t i32)
  global.get $nl i32.const 2 i32.shl local.get $t i32.store offset=0x718000
  global.get $nl i32.const 1 i32.add global.set $nl
  local.get $name
  if
   local.get $name global.get $nl i32.store offset=32
   local.get $name global.get $fn i32.store offset=36
  end)
 ;; gets local or global t, or sets it
 (func $getset (param $t i32) (param $set i32)
  global.get $enc i32.eqz if return end
  local.get $t call $islocal
  if
   i32.const 0x20 local.get $set i32.add call $b
   local.get $t i32.load offset=32 i32.const 1 i32.sub call $uleb
  else
   i32.const 0x23 local.get $set i32.add call $b
   local.get $t i32.load offset=28 call $must call $uleb
  end)
 ;; the index of field f in type k
 (func $fieldidx (param $k i32) (param $f i32) (result i32) (local $a i32) (local $i i32)
  local.get $f call $number if local.get $f call $ival return end
  local.get $k call $tyaddr local.tee $k i32.load offset=12 local.set $a
  loop $l
   local.get $i local.get $k i32.load offset=16 i32.ge_u if call $fail end
   local.get $a i32.load local.get $f i32.ne
   if
    local.get $a i32.const 12 i32.add local.set $a
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end
  local.get $i)
 ;; x.f.g
 (func $fields (param $t i32) (local $n i32) (local $x i32) (local $ty i32) (local $k i32) (local $i i32)
  local.get $t i32.const 46 call $find local.set $n
  local.get $t i32.load local.get $n call $intern local.tee $x i32.const 0 call $getset
  local.get $x call $islocal
  if (result i32) local.get $x i32.load offset=32 i32.const 2 i32.shl i32.load offset=0x717ffc
  else local.get $x i32.load offset=28 i32.const 20 i32.mul i32.load offset=0x6bfff0 end
  local.set $ty
  loop $l
   local.get $n local.get $t i32.load offset=4 i32.lt_u
   if
    local.get $t local.get $n i32.const 1 i32.add call $rest local.tee $t
    i32.const 46 call $find local.set $n
    local.get $ty i32.const 1 call $rest call $tyidx local.tee $k
    local.get $t i32.load local.get $n call $intern call $fieldidx local.set $i
    i32.const 0xfb call $b i32.const 2 call $b
    local.get $k call $uleb local.get $i call $uleb
    local.get $k call $tyaddr i32.load offset=12 local.get $i i32.const 12 i32.mul i32.add i32.load offset=4 local.set $ty
    br $l
   end
  end)
 ;; a type in the type section
 (func $typedef (param $k i32) (local $f i32) (local $n i32) (local $i i32)
  local.get $k call $tyaddr local.set $k
  local.get $k i32.load offset=8 local.get $k i32.load offset=4 i32.const 0 i32.ge_s i32.or
  if
   i32.const 0x50 i32.const 0x4f local.get $k i32.load offset=8 select call $b
   local.get $k i32.load offset=4 i32.const 0 i32.ge_s
   if i32.const 1 call $b local.get $k i32.load offset=4 call $uleb
   else i32.const 0 call $b end
  end
  local.get $k i32.load offset=12 local.set $f
  local.get $k i32.load offset=16 local.set $n
  local.get $k i32.load global.get $w_func i32.eq
  if
   i32.const 0x60 call $b
   local.get $n call $uleb
   loop $l
    local.get $i local.get $n i32.eq if local.get $k i32.load offset=20 call $uleb end
    local.get $i local.get $n local.get $k i32.load offset=20 i32.add i32.lt_u
    if
     local.get $f i32.load offset=4 call $vt
     local.get $f i32.const 12 i32.add local.set $f
     local.get $i i32.const 1 i32.add local.set $i
     br $l
    end
   end
   return
  end
  local.get $k i32.load global.get $w_array i32.eq
  if i32.const 0x5e call $b
  else i32.const 0x5f call $b local.get $n call $uleb end
  loop $l
   local.get $i local.get $n i32.lt_u
   if
    local.get $f i32.load offset=4 call $vt
    local.get $f i32.load offset=8 call $b
    local.get $f i32.const 12 i32.add local.set $f
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end)
 ;; all the types, in one group
 (func $typesec (local $i i32)
  i32.const 0x4e call $b
  global.get $nty call $uleb
  loop $l
   local.get $i global.get $nty i32.lt_u
   if
    local.get $i call $typedef
    local.get $i i32.const 1 i32.add local.set $i
    br $l
   end
  end)
 ;; writes name t with its length, without its quotes
 (func $name (param $t i32) (local $q i32) (local $a i32)
  local.get $t call $first i32.const 34 i32.eq local.set $q
  global.get $o local.set $a
  local.get $q if local.get $t call $bytes
  else local.get $t i32.load local.get $t i32.load offset=4 call $puts end
  local.get $a call $close)
 ;; the header's data, once
 (func $header (local $save i32) (local $a i32) (local $q i32) (local $n i32) (local $t i32)
  global.get $hdr i32.eqz global.get $hdrdone i32.or if return end
  i32.const 1 global.set $hdrdone
  global.get $o local.set $save
  global.get $hdrd i32.const 12 i32.mul i32.const 0x6f0000 i32.add local.set $a
  local.get $a global.get $dp i32.store offset=4
  global.get $dp global.set $o
  call $typesec
  local.get $a global.get $o global.get $dp i32.sub i32.store offset=8
  local.get $a global.get $o i32.store offset=16
  global.get $o global.set $dp
  global.get $hdr local.set $q
  loop $l ;; count them
   local.get $q local.get $n i32.const 2 i32.shl i32.add i32.load global.get $w_close i32.ne
   if local.get $n i32.const 1 i32.add local.set $n br $l end
  end
  local.get $n call $uleb
  loop $l
   local.get $n
   if
    local.get $q i32.load local.set $t
    global.get $w_rt call $name
    local.get $t call $name
    i32.const 0 call $b
    local.get $t i32.load offset=24 call $must global.get $ni i32.sub i32.const 4 i32.shl i32.load offset=0x6a0004 call $uleb
    local.get $q i32.const 4 i32.add local.set $q
    local.get $n i32.const 1 i32.sub local.set $n
    br $l
   end
  end
  local.get $a global.get $o global.get $dp i32.sub i32.store offset=20
  global.get $o global.set $dp
  local.get $save global.set $o)
 ;; strlit t "text"
 (func $strlit (param $t i32) (param $s i32) (local $save i32) (local $i i32) (local $c i32)
  local.get $s i32.load offset=44 i32.eqz
  if
   global.get $o local.set $save
   global.get $dp global.set $o
   local.get $s call $bytes
   global.get $dp local.set $i
   global.get $o global.set $dp
   local.get $s local.get $i call $newdata i32.const 1 i32.add i32.store offset=44
   local.get $save global.set $o
  end
  local.get $s i32.load offset=44 i32.const 1 i32.sub local.set $i
  ;; the element's type gives its size
  local.get $t call $tyidx call $tyaddr i32.load offset=12 i32.load offset=4 i32.load offset=56 local.set $c
  i32.const 0 call $const
  local.get $i i32.const 12 i32.mul i32.load offset=0x6f0008
  local.get $c i32.const 0x7f i32.eq i32.const 1 i32.shl i32.shr_u call $const
  local.get $c i32.const 0x78 i32.ne local.get $c i32.const 0x7f i32.ne i32.and if call $fail end
  i32.const 0xfb call $b i32.const 9 call $b
  local.get $t call $tyidx call $uleb
  local.get $i call $uleb)

 ;; reads ahead to a switch's end for its cases. Cases with no code between share a group
 (func $swscan (local $q i32) (local $dep i32) (local $k i32) (local $v i32) (local $last i32)
  i32.const 0 global.set $swn i32.const 0 global.set $swdef
  i32.const 0x728000 global.set $swc
  global.get $p local.set $q
  loop $l
   local.get $q global.get $nt i32.ge_u if call $fail end
   local.get $q i32.load call $kind local.set $k
   local.get $k i32.const 66 i32.eq local.get $k i32.const 89 i32.eq i32.or ;; B Y w f s
   local.get $k i32.const 119 i32.eq i32.or local.get $k i32.const 102 i32.eq i32.or
   local.get $k i32.const 115 i32.eq i32.or
   if local.get $dep i32.const 1 i32.add local.set $dep end
   local.get $k i32.const 69 i32.eq
   if
    local.get $dep i32.eqz if return end
    local.get $dep i32.const 1 i32.sub local.set $dep
   end
   local.get $dep i32.eqz
   if
    local.get $k i32.const 101 i32.eq if i32.const 1 global.set $swdef end
    local.get $k i32.const 99 i32.eq
    if
     local.get $last local.get $q i32.const 4 i32.sub i32.ne
     if global.get $swn i32.const 1 i32.add global.set $swn end
     local.get $q i32.const 4 i32.add local.tee $q local.set $last
     local.get $q i32.load call $ival local.set $v
     global.get $swc i32.const 0x728000 i32.eq
     if local.get $v global.set $swmin local.get $v global.set $swmax end
     local.get $v global.get $swmin i32.lt_s if local.get $v global.set $swmin end
     local.get $v global.get $swmax i32.gt_s if local.get $v global.set $swmax end
     global.get $swc local.get $v i32.store
     global.get $swc global.get $swn i32.store offset=4
     global.get $swc i32.const 8 i32.add global.set $swc
    end
   end
   local.get $q i32.const 4 i32.add local.set $q
   br $l
  end)
 ;; the group of value v less 1, or the number of groups
 (func $swfind (param $v i32) (result i32) (local $a i32)
  i32.const 0x728000 local.set $a
  loop $l
   local.get $a global.get $swc i32.ge_u if global.get $swn return end
   local.get $a i32.load local.get $v i32.ne
   if local.get $a i32.const 8 i32.add local.set $a br $l end
  end
  local.get $a i32.load offset=4 i32.const 1 i32.sub)

 ;; a word that's not an op: a number, x, =x, :=x or x.f
 (func $word (param $t i32) (local $c i32)
  local.get $t call $number local.tee $c
  if
   local.get $c i32.const 1 i32.eq
   if local.get $t call $ival call $const
   else i32.const 0x44 call $b local.get $t call $f64 end
   return
  end
  global.get $enc i32.eqz if return end
  local.get $t call $first local.tee $c i32.const 61 i32.eq
  if local.get $t i32.const 1 call $rest i32.const 1 call $getset return end
  local.get $c i32.const 58 i32.eq
  if local.get $t i32.const 2 call $rest i32.const 2 call $getset return end
  local.get $t call $islocal local.get $t i32.load offset=28 i32.or
  if local.get $t i32.const 0 call $getset return end
  local.get $t i32.load offset=24
  if i32.const 0x10 call $b local.get $t i32.load offset=24 i32.const 1 i32.sub call $uleb return end
  local.get $t i32.load offset=48
  if local.get $t i32.load offset=52 call $const return end
  local.get $t i32.const 46 call $has i32.eqz if call $fail end
  local.get $t call $fields)

 ;; what follows an op of kind k
 (func $operands (param $k i32) (param $op i32) (local $x i32) (local $y i32) (local $n i32)
  local.get $k i32.const 66 i32.eq ;; B
  if call $optlabel call $blocktype i32.const 0 call $openb return end
  local.get $k i32.const 76 i32.eq if call $tk call $label return end ;; L
  local.get $k i32.const 90 i32.eq if i32.const 0 call $b return end ;; Z
  local.get $k i32.const 122 i32.eq if i32.const 0 call $b i32.const 0 call $b return end ;; z
  local.get $k i32.const 73 i32.eq if call $tk call $ival i64.extend_i32_s call $sleb return end ;; I
  local.get $k i32.const 74 i32.eq if call $tk call $val call $sleb return end ;; J
  local.get $k i32.const 68 i32.eq if call $tk call $f64 return end ;; D
  local.get $k i32.const 77 i32.eq
  if ;; M
   local.get $op i32.const 0xff i32.gt_u if (result i32) i32.const 4 else local.get $op i32.load8_u offset=0x10d8 end
   local.set $y
   loop $l
    call $peek local.tee $x i32.const 61 call $has
    if
     local.get $x call $first i32.const 111 i32.eq
     if call $tk i32.const 7 call $rest call $ival local.set $n br $l end ;; offset=
     local.get $x call $first i32.const 97 i32.eq
     if call $tk i32.const 6 call $rest call $ival i32.ctz local.set $y br $l end ;; align=
    end
   end
   local.get $y call $b local.get $n call $uleb
   return
  end
  local.get $k i32.const 89 i32.eq
  if ;; Y
   call $optlabel local.set $x
   call $blocktype
   global.get $o local.set $n ;; the count goes here
   i32.const 0 call $b
   loop $l
    call $peek call $kind i32.const 75 i32.eq
    if
     local.get $n local.get $n i32.load8_u i32.const 1 i32.add i32.store8
     call $tk i32.load offset=56 local.tee $y call $b
     local.get $y i32.const 2 i32.lt_u
     if call $tk i32.load offset=40 local.set $y global.get $enc if local.get $y call $must call $b end end
     call $tk call $label
     br $l
    end
   end
   local.get $x i32.const 0 call $openb
   return
  end

  ;; the rest only take words, which are looked up when all are known
  call $tk local.set $x
  local.get $k i32.const 80 i32.eq local.get $k i32.const 65 i32.eq i32.or ;; P A N d S take two
  local.get $k i32.const 78 i32.eq i32.or local.get $k i32.const 100 i32.eq i32.or
  local.get $k i32.const 83 i32.eq i32.or
  if call $tk local.set $y end
  global.get $enc i32.eqz if return end
  local.get $k i32.const 71 i32.eq if local.get $x i32.load offset=40 call $must call $uleb return end ;; G
  local.get $k i32.const 98 i32.eq
  if ;; b, $a,$b,$c
   i32.const -1 local.set $n
   local.get $x local.set $y
   loop $l
    local.get $n i32.const 1 i32.add local.set $n
    local.get $y i32.const 44 call $has
    if local.get $y local.get $y i32.const 44 call $find i32.const 1 i32.add call $rest local.set $y br $l end
   end
   local.get $n call $uleb
   loop $l
    local.get $x i32.load local.get $x i32.const 44 call $find call $intern call $label
    local.get $x i32.const 44 call $has
    if local.get $x local.get $x i32.const 44 call $find i32.const 1 i32.add call $rest local.set $x br $l end
   end
   return
  end
  local.get $k i32.const 70 i32.eq
  if ;; F
   local.get $x i32.load offset=24 call $must local.tee $n call $uleb
   local.get $op i32.const 0xd2 i32.eq if local.get $n i32.const 1 i32.store8 offset=0x734000 end
   return
  end
  local.get $k i32.const 84 i32.eq if local.get $x call $tyidx call $uleb return end ;; T
  local.get $k i32.const 86 i32.eq if i32.const 1 call $b local.get $x call $vt return end ;; V
  local.get $k i32.const 88 i32.eq if local.get $x i32.load offset=32 call $must call $uleb return end ;; X
  local.get $k i32.const 103 i32.eq if local.get $x i32.load offset=28 call $must call $uleb return end ;; g
  local.get $k i32.const 72 i32.eq if local.get $x call $heap return end ;; H
  local.get $k i32.const 105 i32.eq if local.get $x call $tyidx call $const return end ;; i
  local.get $k i32.const 83 i32.eq if local.get $x local.get $y call $strlit return end ;; S
  local.get $k i32.const 110 i32.eq
  if ;; n
   call $header
   local.get $x i32.load offset=44 call $must i32.const 12 i32.mul i32.load offset=0x6f0008 call $const
   return
  end
  local.get $x call $tyidx local.tee $n call $uleb ;; P A N d
  local.get $k i32.const 80 i32.eq if local.get $n local.get $y call $fieldidx call $uleb return end
  local.get $k i32.const 65 i32.eq if local.get $y call $tyidx call $uleb return end
  local.get $k i32.const 78 i32.eq if local.get $y call $ival call $uleb return end
  local.get $y i32.load offset=44 call $must call $uleb)

 ;; code up to its end
 (func $body (local $t i32) (local $k i32) (local $op i32) (local $x i32) (local $i i32) (local $incase i32) (local $empty i32) (local $left i32) (local $wasleft i32)
  i32.const 0x720000 global.set $d
  i32.const 0x720000 i32.const 0 i32.store offset=8
  loop $l
   call $tk local.tee $t call $kind local.set $k
   local.get $t i32.load offset=56 local.set $op
   ;; a case right after switch or another case shares its body
   local.get $incase local.get $k i32.const 99 i32.eq i32.and if call $tk drop br $l end
   local.get $incase local.set $empty
   i32.const 0 local.set $incase
   ;; left: this op never goes on to the next. return, unreachable or br
   local.get $left local.set $wasleft
   local.get $k i32.const 45 i32.eq local.get $op i32.eqz local.get $op i32.const 15 i32.eq i32.or i32.and
   local.get $k i32.const 76 i32.eq local.get $op i32.const 12 i32.eq i32.and i32.or local.set $left

   local.get $k i32.const 115 i32.eq
   if ;; switch: a block for it, & one for each group of cases, the innermost with the value
    call $optlabel
    call $swscan
    i32.const 2 call $b i32.const 0x40 call $b
    i32.const 115 call $openb
    global.get $swn global.get $swdef i32.add local.set $i
    loop $c
     i32.const 2 call $b i32.const 0x40 call $b
     i32.const 0 i32.const 99 call $openb
     local.get $i i32.const 1 i32.sub local.tee $i br_if $c
    end
    global.get $d i32.const 118 i32.store offset=8
    br $l
   end
   local.get $k i32.const 99 i32.eq i32.const 118 call $inside i32.and
   if ;; the first case: the value is there now
    global.get $swmin if global.get $swmin call $const i32.const 0x6b call $b end
    i32.const 0x0e call $b
    global.get $swmax global.get $swmin i32.sub i32.const 1 i32.add call $uleb
    global.get $swmin local.set $i
    loop $c
     local.get $i call $swfind call $uleb
     local.get $i i32.const 1 i32.add local.tee $i
     global.get $swmax i32.le_s br_if $c
    end
    global.get $swn call $uleb
    i32.const 0x0b call $b
    call $closeb
    call $tk drop
    i32.const 1 local.set $incase
    br $l
   end
   local.get $k i32.const 99 i32.eq local.get $k i32.const 101 i32.eq i32.or
   if ;; case or default
    i32.const 99 call $inside i32.eqz if call $fail end
    local.get $k i32.const 99 i32.eq if call $tk drop i32.const 1 local.set $incase end
    local.get $empty local.get $wasleft i32.or i32.eqz
    if ;; br out of the switch
     global.get $d local.set $x
     loop $c
      local.get $x i32.load offset=8 i32.const 115 i32.ne
      if local.get $x i32.const 20 i32.sub local.set $x br $c end
     end
     i32.const 0x0c call $b
     global.get $d local.get $x i32.sub i32.const 20 i32.div_u call $uleb
    end
    i32.const 0x0b call $b
    call $closeb
    br $l
   end
   local.get $k i32.const 69 i32.eq
   if ;; end
    i32.const 121 call $inside if i32.const 0x0b call $b call $closeb end
    i32.const 111 call $inside
    if ;; of a for: add 1 to the counter & go back
     global.get $d i32.const 20 i32.sub i32.load offset=12 local.tee $x i32.const 0 call $getset
     i32.const 1 call $const i32.const 0x6a call $b
     local.get $x i32.const 1 call $getset
     i32.const 0x0c call $b i32.const 1 call $b i32.const 0x0b call $b
     call $closeb
    end
    i32.const 100 call $inside
    if i32.const 0x0c call $b i32.const 1 call $b i32.const 0x0b call $b call $closeb end
    i32.const 0x0b call $b
    global.get $d i32.const 0x720000 i32.eq if return end
    loop $c
     i32.const 116 call $inside
     if call $closeb i32.const 0x0b call $b br $c end
    end
    call $closeb
    br $l
   end
   local.get $k i32.const 108 i32.eq
   if global.get $d i32.const 1 i32.store offset=4 i32.const 5 call $b br $l end ;; else
   local.get $k i32.const 116 i32.eq
   if ;; then
    global.get $d i32.load offset=4 i32.eqz if call $fail end
    i32.const 4 call $b
    call $optlabel call $blocktype i32.const 116 call $openb
    br $l
   end
   local.get $k i32.const 119 i32.eq
   if i32.const 3 call $b i32.const 0x40 call $b call $optlabel i32.const 119 call $openb br $l end ;; while
   local.get $k i32.const 102 i32.eq
   if ;; for
    i32.const 3 call $b i32.const 0x40 call $b
    call $optlabel local.set $x
    i32.const 0 i32.const 102 call $openb
    global.get $d local.get $x i32.store offset=16
    global.get $d call $tk local.tee $x i32.store offset=12
    local.get $x i32.const 0 call $getset
    br $l
   end
   local.get $k i32.const 111 i32.eq
   if ;; do
    i32.const 102 call $inside
    if
     i32.const 0x48 call $b i32.const 4 call $b i32.const 0x40 call $b
     global.get $d i32.const 108 i32.store offset=8
     global.get $d i32.load offset=16 local.set $x
     i32.const 0 i32.const 111 call $openb
     local.get $x
     if i32.const 2 call $b i32.const 0x40 call $b local.get $x i32.const 121 call $openb end
    else
     i32.const 119 call $inside i32.eqz if call $fail end
     i32.const 4 call $b i32.const 0x40 call $b
     global.get $d i32.const 108 i32.store offset=8
     i32.const 0 i32.const 100 call $openb
    end
    br $l
   end
   local.get $k i32.const 79 i32.eq
   if ;; local
    loop $c
     call $peek call $colon local.tee $i
     if
      call $tk local.set $x
      global.get $enc
      if
       local.get $x i32.load local.get $i call $intern
       local.get $x local.get $i i32.const 1 i32.add call $rest
       call $addlocal
      end
      br $c
     end
    end
    br $l
   end
   local.get $k i32.const 67 i32.eq
   if ;; C: a ref type, whose ? or & picks the opcode
    call $tk local.set $x
    i32.const 0xfb call $b
    local.get $op local.get $x call $first i32.const 63 i32.eq i32.add call $b
    global.get $enc if local.get $x i32.const 1 call $rest call $heap end
    br $l
   end
   ;; words that aren't ops: no kind, or r p h K
   local.get $k i32.eqz local.get $k i32.const 114 i32.eq i32.or local.get $k i32.const 112 i32.eq i32.or
   local.get $k i32.const 104 i32.eq i32.or local.get $k i32.const 75 i32.eq i32.or
   if local.get $t call $word br $l end
   local.get $k i32.const 83 i32.eq local.get $k i32.const 105 i32.eq i32.or local.get $k i32.const 110 i32.eq i32.or
   i32.eqz
   if ;; not S i n, which aren't real ops
    local.get $op i32.const 0xff i32.gt_u if local.get $op i32.const 8 i32.shr_u call $b end
    local.get $op call $b
   end
   local.get $k i32.const 45 i32.eq br_if $l
   local.get $k local.get $op call $operands
   br $l
  end)

 ;; the code of func i, to the end of all funcs' code at e. Gives the new end
 (func $genfunc (param $i i32) (param $e i32) (result i32) (local $a i32) (local $f i32) (local $n i32) (local $len i32) (local $cnt i32) (local $q i32)
  global.get $fn i32.const 1 i32.add global.set $fn
  i32.const 0 global.set $nl
  local.get $i i32.const 4 i32.shl i32.const 0x6a0000 i32.add local.set $a
  local.get $a i32.load offset=12 local.set $f
  local.get $a i32.load offset=4 call $tyaddr i32.load offset=16 local.set $n
  loop $l
   global.get $nl local.get $n i32.lt_u
   if
    local.get $f i32.load local.get $f i32.load offset=4 call $addlocal
    local.get $f i32.const 12 i32.add local.set $f
    br $l
   end
  end
  local.get $a i32.load offset=8 global.set $p
  i32.const 0x900000 global.set $o
  i32.const 1 global.set $enc
  call $body
  global.get $o i32.const 0x900000 i32.sub local.set $len
  local.get $e global.set $o
  ;; the locals, runs of one type together
  global.get $o local.set $q
  i32.const 0 call $b
  loop $l
   local.get $n global.get $nl i32.lt_u
   if
    local.get $n i32.const 2 i32.shl i32.load offset=0x718000 local.set $f
    i32.const 0 local.set $cnt
    loop $c
     local.get $cnt i32.const 1 i32.add local.set $cnt
     local.get $n i32.const 1 i32.add local.tee $n global.get $nl i32.lt_u
     if local.get $n i32.const 2 i32.shl i32.load offset=0x718000 local.get $f i32.eq br_if $c end
    end
    local.get $cnt call $uleb
    local.get $f call $vt
    local.get $q local.get $q i32.load8_u i32.const 1 i32.add i32.store8
    br $l
   end
  end
  i32.const 0x900000 local.get $len call $puts
  local.get $e call $close
  global.get $o)
 ;; the globals section: 0 or null when there's no start value
 (func $globals (local $i i32) (local $a i32) (local $t i32) (local $s i32) (local $n i32)
  loop $l
   local.get $i global.get $ng i32.lt_u
   if
    local.get $i i32.const 20 i32.mul i32.const 0x6c0000 i32.add local.set $a
    local.get $i i32.const 1 i32.add local.set $i
    local.get $a i32.load offset=4 local.tee $t call $vt
    local.get $a i32.load offset=8 call $b
    local.get $a i32.load offset=16
    if ;; a string: each byte, & array.new_fixed
     global.get $o local.set $s
     global.get $dp global.set $o
     local.get $a i32.load offset=12 call $bytes
     global.get $o global.get $dp i32.sub local.set $n
     local.get $s global.set $o
     global.get $dp local.set $s
     loop $c
      local.get $s global.get $dp local.get $n i32.add i32.lt_u
      if
       local.get $s i32.load8_u call $const
       local.get $s i32.const 1 i32.add local.set $s
       br $c
      end
     end
     i32.const 0xfb call $b i32.const 8 call $b
     local.get $a i32.load offset=16 call $tyidx call $uleb
     local.get $n call $uleb
     i32.const 0x0b call $b
     br $l
    end
    local.get $a i32.load offset=12
    if
     global.get $fn i32.const 1 i32.add global.set $fn
     local.get $a i32.load offset=12 global.set $p
     i32.const 1 global.set $enc
     call $body
     br $l
    end
    local.get $t call $kind i32.const 114 i32.eq
    if
     local.get $t i32.load offset=56 local.tee $n i32.const 0x7b i32.gt_u
     if ;; i32 i64 f32 f64: the const op, & its zeros
      i32.const 0xc0 local.get $n i32.sub call $b
      i32.const 0 call $b
      local.get $n i32.const 0x7e i32.lt_u
      if
       i32.const 3 i32.const 7 local.get $n i32.const 0x7d i32.eq select local.set $n
       loop $c
        i32.const 0 call $b
        local.get $n i32.const 1 i32.sub local.tee $n br_if $c
       end
      end
     else
      i32.const 0xd0 call $b local.get $n call $b
     end
    else
     i32.const 0xd0 call $b local.get $t i32.const 1 call $rest call $heap
    end
    i32.const 0x0b call $b
    br $l
   end
  end)

 ;; each section is written with its length put in after
 (func $section (param $id i32) (result i32)
  local.get $id call $b
  global.get $o)
 (func $sections (param $code i32) (local $s i32) (local $i i32) (local $a i32) (local $t i32) (local $n i32)
  global.get $o i32.const 0x6d736100 i32.store ;; how wasm files start
  global.get $o i32.const 1 i32.store offset=4
  global.get $o i32.const 8 i32.add global.set $o
  i32.const 1 call $section
  i32.const 1 call $b
  call $typesec
  call $close
  global.get $ni
  if
   i32.const 2 call $section local.set $s
   global.get $ni call $uleb
   loop $l
    local.get $i i32.const 12 i32.mul i32.const 0x6d0000 i32.add local.tee $a
    i32.load call $name
    local.get $a i32.load offset=4 call $name
    i32.const 0 call $b
    local.get $a i32.load offset=8 call $uleb
    local.get $i i32.const 1 i32.add local.tee $i global.get $ni i32.lt_u br_if $l
   end
   local.get $s call $close
  end
  i32.const 3 call $section local.set $s
  global.get $nf call $uleb
  i32.const 0 local.set $i
  loop $l
   local.get $i i32.const 4 i32.shl i32.load offset=0x6a0004 call $uleb
   local.get $i i32.const 1 i32.add local.tee $i global.get $nf i32.lt_u br_if $l
  end
  local.get $s call $close
  global.get $mem
  if
   i32.const 5 call $section
   i32.const 1 call $b i32.const 0 call $b global.get $memmin call $uleb
   call $close
  end
  global.get $ntag
  if
   i32.const 13 call $section
   i32.const 1 call $b i32.const 0 call $b global.get $tagty call $uleb
   call $close
  end
  global.get $ng
  if
   i32.const 6 call $section
   global.get $ng call $uleb
   call $globals
   call $close
  end
  global.get $nx
  if
   i32.const 7 call $section local.set $s
   global.get $nx call $uleb
   i32.const 0 local.set $i
   loop $l
    local.get $i i32.const 3 i32.shl i32.const 0x6e0000 i32.add local.tee $a
    i32.load offset=4 call $name
    local.get $a i32.load local.tee $t i32.load offset=24
    if i32.const 0 call $b local.get $t i32.load offset=24 i32.const 1 i32.sub call $uleb
    else
     local.get $t global.get $mem i32.eq
     if i32.const 2 call $b i32.const 0 call $b
     else i32.const 3 call $b local.get $t i32.load offset=28 call $must call $uleb end
    end
    local.get $i i32.const 1 i32.add local.tee $i global.get $nx i32.lt_u br_if $l
   end
   local.get $s call $close
  end
  global.get $start
  if
   i32.const 8 call $section
   global.get $start i32.load offset=24 call $must call $uleb
   call $close
  end
  ;; funcs that ref.func names
  i32.const 0 local.set $i
  loop $l
   local.get $n local.get $i i32.load8_u offset=0x734000 i32.add local.set $n
   local.get $i i32.const 1 i32.add local.tee $i global.get $ni global.get $nf i32.add i32.lt_u br_if $l
  end
  local.get $n
  if
   i32.const 9 call $section
   i32.const 1 call $b i32.const 3 call $b i32.const 0 call $b
   local.get $n call $uleb
   i32.const 0 local.set $i
   loop $l
    local.get $i i32.load8_u offset=0x734000 if local.get $i call $uleb end
    local.get $i i32.const 1 i32.add local.tee $i global.get $ni global.get $nf i32.add i32.lt_u br_if $l
   end
   call $close
  end
  call $header
  global.get $nd
  if
   i32.const 12 call $section global.get $nd call $uleb call $close
  end
  i32.const 10 call $section
  global.get $nf call $uleb
  i32.const 0xa00000 local.get $code call $puts
  call $close
  global.get $nd
  if
   i32.const 11 call $section local.set $s
   global.get $nd call $uleb
   i32.const 0 local.set $i
   loop $l
    local.get $i i32.const 12 i32.mul i32.const 0x6f0000 i32.add local.tee $a
    i32.load i32.const 0 i32.lt_s
    if i32.const 1 call $b
    else i32.const 0 call $b local.get $a i32.load call $const i32.const 0x0b call $b end
    local.get $a i32.load offset=8 call $uleb
    local.get $a i32.load offset=4 local.get $a i32.load offset=8 call $puts
    local.get $i i32.const 1 i32.add local.tee $i global.get $nd i32.lt_u br_if $l
   end
   local.get $s call $close
  end)

 ;; gives the words in the list at a their records, & with ops their opcodes
 (func $words (param $a i32) (local $s i32) (local $op i32) (local $k i32) (local $r i32)
  loop $l
   local.get $a i32.load8_u i32.eqz if return end
   local.get $a local.set $s
   loop $c
    local.get $a i32.const 1 i32.add local.tee $a i32.load8_u i32.const 32 i32.ne br_if $c
   end
   local.get $s i32.load8_u i32.const 61 i32.eq local.get $a local.get $s i32.sub i32.const 1 i32.gt_u i32.and
   if ;; =xxK
    i32.const 0 local.set $op
    loop $c
     local.get $s i32.const 1 i32.add local.tee $s local.get $a i32.const 1 i32.sub i32.lt_u
     if
      local.get $op i32.const 4 i32.shl local.get $s i32.load8_u call $hex i32.add local.set $op
      br $c
     end
    end
    local.get $s i32.load8_u local.set $k
   else
    local.get $s local.get $a local.get $s i32.sub call $intern local.set $r
    local.get $k
    if
     local.get $r local.get $op i32.store offset=56
     local.get $r local.get $k i32.store8 offset=60
     local.get $op i32.const 1 i32.add local.set $op
    end
   end
   local.get $a i32.const 1 i32.add local.set $a
   br $l
  end)
 (func (export "_start") (local $i i32) (local $e i32)
  i32.const 0 i32.const 0x100000 i32.store
  i32.const 4 i32.const 0xffff0 i32.store
  loop $l
   i32.const 0 i32.const 0 i32.const 1 i32.const 8 call $fd_read drop
   i32.const 0 i32.const 0 i32.load i32.const 8 i32.load i32.add i32.store
   i32.const 4 i32.const 4 i32.load i32.const 8 i32.load i32.sub i32.store
   i32.const 8 i32.load br_if $l
  end
  i32.const 0x1000 call $words
  i32.const 0x1200 call $words
  call $expand
  call $declare
  call $place
  i32.const 0xa00000 local.set $e
  loop $l
   local.get $i local.get $e call $genfunc local.set $e
   local.get $i i32.const 1 i32.add local.tee $i global.get $nf i32.lt_u br_if $l
  end
  i32.const 0xb00000 global.set $o
  local.get $e i32.const 0xa00000 i32.sub call $sections
  i32.const 0 i32.const 0xb00000 i32.store
  i32.const 4 global.get $o i32.const 0xb00000 i32.sub i32.store
  i32.const 1 i32.const 0 i32.const 1 i32.const 8 call $fd_write drop)
)
