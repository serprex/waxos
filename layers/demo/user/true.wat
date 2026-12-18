;; true: does nothing & succeeds. Text format works too: waxhost compiles .wat when it loads it
(module
  (memory (export "memory") 0)
  (func (export "_start")))
