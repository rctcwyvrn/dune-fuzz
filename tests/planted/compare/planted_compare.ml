(* Bugs behind a single comparison that is hard to guess, so that branches are no help. They
   need afl-fuzz -r, which rewards inputs that get closer. *)
open! Core

let%test_unit "integer" =
  Quickcheck.test Int.quickcheck_generator ~sexp_of:[%sexp_of: int] ~f:(fun x ->
    if x land 0xffff_ffff = 0x1234_5678 then failwith "planted bug")
;;

let%test_unit "string" =
  Quickcheck.test String.quickcheck_generator ~sexp_of:[%sexp_of: string] ~f:(fun s ->
    if String.equal s (Sys.opaque_identity "magic") then failwith "planted bug")
;;

(* The compiler turns this into comparisons of eight bytes each. *)
let%test_unit "string pattern" =
  Quickcheck.test String.quickcheck_generator ~sexp_of:[%sexp_of: string] ~f:(function
    | "secret" -> failwith "planted bug"
    | _ -> ())
;;
