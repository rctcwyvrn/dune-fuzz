(* Text to parse, put together from the words of a language. Bytes alone would rarely get far. *)
open! Core

type t =
  | Word of char (* an index into the words, modulo their number *)
  | Byte of char
  | Repeat of char * char (* a word, many times: for deep nesting *)
[@@deriving quickcheck, sexp_of]

let max_size = 16384

let concat ?(max_size = max_size) ~words list =
  let word c = words.(Char.to_int c % Array.length words) in
  let buffer = Buffer.create 256 in
  let add s = if Buffer.length buffer < max_size then Buffer.add_string buffer s in
  List.iter list ~f:(function
    | Byte c -> add (String.of_char c)
    | Word c -> add (word c)
    | Repeat (c, times) ->
      for _ = 1 to 8 * Char.to_int times do
        add (word c)
      done);
  String.prefix (Buffer.contents buffer) max_size
;;
