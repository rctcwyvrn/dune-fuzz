(* A library that only its own dune project can see. *)
open! Core

let%expect_test "private" =
  Quickcheck.test Int.quickcheck_generator ~sexp_of:[%sexp_of: int] ~f:(fun x ->
    if x land 0xff = 0x12 then failwith "planted bug")
;;
