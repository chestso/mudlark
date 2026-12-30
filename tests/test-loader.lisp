;; test-loader.lisp - Load test helpers and core tintin modules in dependency order
(fs:load "tests/test-helpers.lisp")
(fs:load "lisp/contrib/tintin-state.lisp")
(fs:load "lisp/contrib/tintin-utils.lisp")
(fs:load "lisp/contrib/tintin-colors.lisp")
(fs:load "lisp/contrib/tintin-patterns.lisp")
(fs:load "lisp/contrib/tintin-parsing.lisp")
(fs:load "lisp/contrib/tintin-speedwalk.lisp")
(fs:load "lisp/contrib/tintin-highlights.lisp")
