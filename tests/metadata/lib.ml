let small x =
  if x > 0
  then x + 1
  else 0

let same = function
  | 0 -> print_endline "zero"
  | 1 -> print_endline "other"
  | _ -> print_endline "other"
