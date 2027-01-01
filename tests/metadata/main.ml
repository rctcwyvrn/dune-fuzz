let constant = function
  | `A -> 1
  | `B -> 2
  | `C -> 3

let shape = function
  | Some y when y > 5 ->
    y + 1
  | Some _ ->
    2
  | None ->
    3

let guarded f =
  try f () with
  | Not_found ->
    7
  | Failure s ->
    String.length s

let optional ?(by = 2) x =
  if by = 2 && x > 1 then
    x * by
  else
    by

let loop n =
  for _ = 1 to n do
    ignore (Sys.opaque_identity n)
  done;
  let i = ref n in
  while !i > 100 do
    decr i
  done

let exn_match f =
  match f () with
  | 0 | exception Exit ->
    "both"
  | _ ->
    "value"

let never () =
  print_endline "never"

let () =
  let o = Sys.opaque_identity in
  assert (constant (o `B) = 2);
  assert (shape (o (Some 3)) = 2);
  assert (shape (o None) = 3);
  assert (guarded (fun () -> failwith "abc") = 3);
  assert (optional (o 5) = 10);
  loop (o 3);
  assert (exn_match (fun () -> raise Exit) = "both");
  assert (Lib.small (o 4) = 5);
  Lib.same (o 2)
