(** Runs quickcheck tests under AFL++. Linking this module redirects every quickcheck
    test, so it must be initialised before the tests are. *)

(** Call once all test modules are initialised. Reaching it means that no fuzzing
    happened: exits with 0 after [--list], and with 2 if the target has no quickcheck
    test. *)
val finish : unit -> _
