(* Bugs for the fuzzer to find, one for each way that tests reach quickcheck. ../check.sh
   looks them up by the names of the tests. *)
open! Core
open! Expect_test_helpers_core

(* Too rare for ordinary quickcheck, which gives up after 10,000 tries. There is a branch per
   byte because coverage is no help in guessing two at once. *)
let bug x =
  if x land 0xff = 0x34 then if (x lsr 8) land 0xff = 0x12 then failwith "planted bug"
;;

let%expect_test "Quickcheck.test" =
  Quickcheck.test Int.quickcheck_generator ~sexp_of:[%sexp_of: int] ~f:bug
;;

let%test_unit "Quickcheck.test in a unit test" =
  Quickcheck.test Int.quickcheck_generator ~sexp_of:[%sexp_of: int] ~f:bug
;;

let%expect_test "quickcheck_m" =
  quickcheck_m (module Int) ~f:(fun x ->
    print_endline "noise";
    bug x)
;;

let%expect_test "quick_test" =
  let%quick_test prop (x : int) = bug x in
  [%expect {| |}]
;;

module Make (M : sig
    val f : int -> unit
  end) =
struct
  let%expect_test "functor" = Quickcheck.test Int.quickcheck_generator ~f:M.f
end

module _ = Make (struct
    let f = ignore
  end)

module _ = Make (struct
    let f = bug
  end)

let%expect_test "not a property" =
  Quickcheck.test_can_generate Int.quickcheck_generator ~f:(fun x -> x = 0)
;;
