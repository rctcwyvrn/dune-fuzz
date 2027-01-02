(* Bugs that only show in how much memory is asked for. None of it is ever written to. *)
open! Core

let allocate bytes = ignore (Sys.opaque_identity (Bytes.create bytes) : Bytes.t)
let gib = 1 lsl 30

let%test_unit "at once" =
  Quickcheck.test String.quickcheck_generator ~sexp_of:[%sexp_of: string] ~f:(fun s ->
    if String.mem s '!' then allocate (8 * gib) (* planted bug *))
;;

let%test_unit "at once, caught" =
  Quickcheck.test String.quickcheck_generator ~sexp_of:[%sexp_of: string] ~f:(fun s ->
    if String.mem s '!' then ( try allocate (8 * gib) with _ -> ()) (* planted bug *))
;;

let%test_unit "in total" =
  Quickcheck.test String.quickcheck_generator ~sexp_of:[%sexp_of: string] ~f:(fun s ->
    if String.mem s '!' then for _ = 1 to 100 do allocate (gib / 32) done (* planted bug *))
;;
