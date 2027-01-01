open! Base

external listing : unit -> bool = "dune_fuzz_listing"
external probing : unit -> bool = "dune_fuzz_probing"
external occurrence : unit -> int = "dune_fuzz_occurrence"
external print_target : string -> unit = "dune_fuzz_print_target"
external exit_now : int -> 'a = "dune_fuzz_exit_now"
external set_coverage : bool -> unit = "dune_fuzz_set_coverage" [@@noalloc]
external start : (string -> bool) -> unit = "dune_fuzz_start"

let run_one prepare bytes =
  let result =
    Or_error.try_with_join ~backtrace:true (fun () ->
      let test = prepare bytes in
      set_coverage true;
      test ())
  in
  set_coverage false;
  match result with
  | Ok () -> true
  | Error error ->
    Stdio.eprintf "%s\n%!" (Error.to_string_hum error);
    false
;;

(* Counts the quickcheck calls made so far at each location. *)
let calls = Hashtbl.create (module String)

let next_occurrence location =
  Hashtbl.incr calls location;
  Hashtbl.find_exn calls location
;;

let list_current_test () =
  match Or_null.to_option (Ppx_inline_test_lib.get_current_test ()) with
  | None -> ()
  | Some { filename; line_number; _ } ->
    let location = Printf.sprintf "%s:%d" filename line_number in
    (match next_occurrence location with
     | 1 -> print_target location
     | n -> print_target (Printf.sprintf "%s#%d" location n))
;;

(* Generates a few inputs that end in records, since the generator may not always make a
   list. The records' format is in splittable_random. *)
let takes_sequence prepare =
  let open Base_quickcheck in
  for i = 0 to 15 do
    let head = String.make 32 (Char.of_int_exn (i * 17)) in
    try ignore (prepare (head ^ "\x5a\xa5") : unit -> unit Or_error.t) with
    | _ -> ()
  done;
  !Fuzz_hook.made_sequence
;;

let () =
  set_coverage false;
  Base_quickcheck.Fuzz_hook.loop
  := Some
       (fun prepare ->
         if listing ()
         then list_current_test ()
         else if next_occurrence "target" = occurrence ()
         then
           if probing ()
           then exit_now (if takes_sequence prepare then 0 else 1)
           else start (run_one prepare))
;;

let finish () =
  (* Exiting normally would make ppx_expect compare the output of tests that we cut
     short. *)
  if listing () then exit_now 0;
  Stdio.eprintf "dune_fuzz: no quickcheck test at that target; see --list\n%!";
  exit_now 2
;;
