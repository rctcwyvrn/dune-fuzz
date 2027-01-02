(* Saved inputs must keep their meaning when a harness gets another operation. Compares what
   every possible choice makes of two versions of a type. *)
open! Base
open Base_quickcheck.Export

module Before = struct
  type t =
    | Open
    | Write of bool [@quickcheck.weight 4.]
    | Seek
    | Close [@quickcheck.weight 0.5]
    | Group of t
  [@@deriving quickcheck, sexp_of]
end

(* [Sync] is new, in the middle, and two others have moved. *)
module After = struct
  type t =
    | Close [@quickcheck.weight 0.5]
    | Open
    | Sync
    | Write of bool [@quickcheck.weight 4.]
    | Group of t
    | Seek
  [@@deriving quickcheck, sexp_of]
end

module Before_tag = struct
  type t =
    [ `Left
    | `Right
    | `Up
    ]
  [@@deriving quickcheck, sexp_of]
end

module After_tag = struct
  type t =
    [ `Down
    | `Up
    | `Left
    | `Right
    ]
  [@@deriving quickcheck, sexp_of]
end

let draws = 0x10000

(* The constructor that each choice, of two bytes, leads to. *)
let choices generator sexp_of ~size =
  Array.init draws ~f:(fun draw ->
    let bytes = String.of_char_list (List.map [ draw % 256; draw / 256 ] ~f:Char.of_int_exn) in
    let random = Splittable_random.of_bytes bytes in
    match (sexp_of (Base_quickcheck.Generator.generate generator ~size ~random) : Sexp.t) with
    | Atom name | List (Atom name :: _) -> name
    | List _ -> failwith "no constructor")
;;

let check name ~added ~share before after =
  let taken = ref 0 in
  Array.iter2_exn before after ~f:(fun old now ->
    if String.equal now added
    then Int.incr taken
    else if not (String.equal old now)
    then failwith (Printf.sprintf "%s: a choice went from %s to %s" name old now));
  let part = Float.of_int !taken /. Float.of_int draws in
  if Float.( > ) (Float.abs (part -. share)) 0.03
  then failwith (Printf.sprintf "%s: %s takes %f, not %f" name added part share);
  Stdio.printf "checked %s: %s takes %.3f\n" name added part
;;

let () =
  let variant size =
    ( choices [%quickcheck.generator: Before.t] [%sexp_of: Before.t] ~size
    , choices [%quickcheck.generator: After.t] [%sexp_of: After.t] ~size )
  in
  let before, after = variant 5 in
  check "recursive" ~added:"Sync" ~share:(1. /. 8.5) before after;
  let writes = Array.count before ~f:(String.equal "Write") in
  let part = Float.of_int writes /. Float.of_int draws in
  if Float.( > ) (Float.abs (part -. (4. /. 7.5))) 0.03
  then failwith (Printf.sprintf "weights: Write takes %f" part);
  (* Without the recursive constructor. *)
  let before, after = variant 0 in
  check "not recursive" ~added:"Sync" ~share:(1. /. 7.5) before after;
  check
    "polymorphic"
    ~added:"Down"
    ~share:0.25
    (choices [%quickcheck.generator: Before_tag.t] [%sexp_of: Before_tag.t] ~size:5)
    (choices [%quickcheck.generator: After_tag.t] [%sexp_of: After_tag.t] ~size:5)
;;
