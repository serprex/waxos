;; false: does nothing & fails, with status 1
(module
  (import "wasi_snapshot_preview1" "proc_exit" (func (param i32)))
  (memory (export "memory") 0)
  (func (export "_start") i32.const 1 call 0))
