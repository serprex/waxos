;; for check.sh: what wat reads, in all its forms. Not meant to run
(module
 (import "wasi_snapshot_preview1" "fd_write" (func $w (param i32 i32 i32 i32) (result i32)))
 (memory (export "memory") 2)
 (global $g (mut i32) (i32.const 200)) (global $k i64 (i64.const -5))
 (func $f (param $a i32) (param i64 i64) (result i32) (local $x i32) (local $y i32 ) (local $z i64) (local $d f64)
  local.get $a i32.const 0x7f i32.add local.set $x
  block $o (result i32)
   loop $l
    local.get $x i32.const 300 i32.lt_u
    if $q
     local.get $x call $later local.set $x br $l
    else
     block block $o br $o end end
    end
   end
   local.get $x
  end
  local.get 1 i32.wrap_i64 i32.add
  i64.const -1 f64.reinterpret_i64 local.set $d)
 (func $later (param $a i32) (result i32)
  block $c block $b block $a0
   local.get $a i32.const 3 i32.and br_table $a0 $b $c
  end end end
  local.get $a i32.const 16 i32.add)
 (func (export "_start") (local i32 i32 i64 i32)
  i32.const 0 i32.const 100 i32.store
  i32.const 0 i32.const 22 i32.store offset=4
  i32.const 1 i64.const 7 i64.const -9 call $f global.set $g
  i32.const 132 global.get $g i32.store8
  i32.const 100 i32.load8_u offset=0x10 drop i32.const 0 i64.load16_s offset=200 i64.popcnt f64.convert_i64_s f64.sqrt drop
  i32.const 1 i32.const 0 i32.const 1 i32.const 8 call $w drop
  memory.size memory.grow drop i32.const -2147483648 i32.const 0xffffffff i32.or drop)
 (data (i32.const 100) "hi \"there\" \41\t\\ \e2\82\ac" "\n....")
(func $floats (param $a i32) (result f64)
	local.get $a local.get $a f32.load f64.promote_f32 f32.demote_f64 f32.store offset=4
	local.get $a local.get $a i32.load f32.reinterpret_i32 i32.reinterpret_f32 i32.store
	local.get $a f32.load offset=8 f64.promote_f32)
)
