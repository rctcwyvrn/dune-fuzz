(* A bug that needs several operations in the right order, each with the right argument. *)
open! Core

module Op = struct
  type t =
    | Connect
    | Login of char
    | Send of
        { channel : char
        ; data : string
        }
    | Commit
    | Close
  [@@deriving quickcheck, sexp_of]
end

module State = struct
  type t =
    | Closed
    | Connected
    | Logged_in of int (* messages sent, each on the channel after the last *)
    | Committed
end

let step (state : State.t) (op : Op.t) : State.t =
  match state, op with
  | Closed, Connect -> Connected
  | Connected, Login 'k' -> Logged_in 0
  | Logged_in n, Send { channel; data = _ } when Char.to_int channel % 16 = n + 3 ->
    if n = 0 then Logged_in 1 else if n = 1 then Logged_in 2 else Logged_in 3
  | Logged_in 3, Commit -> Committed
  | Committed, Close -> failwith "planted bug"
  | _, Close -> Closed
  | _, (Connect | Login _ | Send _ | Commit) -> state
;;

let%test_unit "sequence" =
  Quickcheck.test [%quickcheck.generator: Op.t list] ~sexp_of:[%sexp_of: Op.t list] ~f:(fun ops ->
    ignore (List.fold ops ~init:State.Closed ~f:step : State.t))
;;

(* A bug in how operations on several handles interact. *)
module Handle_op = struct
  type t =
    | Open
    | Write of int * char
    | Close of int
  [@@deriving quickcheck, sexp_of]
end

let%test_unit "handles" =
  Quickcheck.test
    [%quickcheck.generator: Handle_op.t list]
    ~sexp_of:[%sexp_of: Handle_op.t list]
    ~f:(fun ops ->
      let slots = Array.create ~len:4 `Never in
      let slot i = i land 3 in
      List.iter ops ~f:(function
        | Handle_op.Open ->
          (match Array.findi slots ~f:(fun _ slot -> not (phys_equal slot `Open)) with
           | Some (i, _) -> slots.(i) <- `Open
           | None -> ())
        | Close i ->
          let i = slot i in
          if phys_equal slots.(i) `Open then slots.(i) <- `Closed
        | Write (i, c) ->
          (* Slot 3 is only used once the others are open. *)
          (match slot i, slots.(slot i) with
           | 3, `Closed ->
             if Char.equal c '!' then if phys_equal slots.(0) `Closed then failwith "planted bug"
           | _, (`Open | `Closed | `Never) -> ())))
;;
