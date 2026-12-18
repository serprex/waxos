;; true: does nothing & succeeds. run.sh builds .wat files with wasm-tools
(module
  (memory (export "memory") 0)
  (func (export "_start")))
