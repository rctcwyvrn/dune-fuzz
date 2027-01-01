(* JSON read by jsonaf. No text may make it raise, how the text is split must not matter, what
   it writes must read back the same, and valid JSON must be understood. *)
open! Core

let words =
  [| "{"; "}"; "["; "]"; ","; ":"; "\""; "\\"; " "; "\n"; "\t"; "\r"; "null"; "true"; "false"
   ; "\"\""; "\"a\":"; "[["; "{\"a\":"; "[{"; "]]"; "0"; "-"; "+"; "."; "e"; "E"; "1e5"
   ; "-0.0"; "1e999"; "4611686018427387904"; "0x1"; "1_0"; "\\u"; "\\u0000"; "\\u00e9"
   ; "\\uD83D"; "\\uDE00"; "\\uD83D\\uDE00"; "\\uFFFF"; "\\n"; "\\\""; "\\\\"; "\\/"; "\\x"
   ; "\"abcdefgh\""; "abcdefgh"; "\xc3\xa9"; "\xff"; "\000"; "\127"; "<"; "/"; "'"
  |]
;;

let equal = Jsonaf.exactly_equal
let equal_result = [%equal: (Jsonaf.With_structural_compare.t, unit) Result.t]

let parse text =
  match Jsonaf.parse text with
  | result -> result
  | exception exn -> raise_s [%message "parsing raised" (text : string) (exn : exn)]
;;

let require_parses what ~text ~expected =
  match parse text with
  | Ok t when equal t expected -> ()
  | result ->
    raise_s
      [%message what (text : string) (expected : Jsonaf.t) (result : Jsonaf.t Or_error.t)]
;;

let parse_in_pieces text sizes =
  let open Angstrom.Buffered in
  let sizes = Array.of_list_map sizes ~f:(fun c -> 1 + (Char.to_int c % 32)) in
  let rec feed state ~pos ~i =
    if pos = String.length text
    then feed_eof state
    else (
      let size =
        if Array.is_empty sizes then String.length text else sizes.(i % Array.length sizes)
      in
      let len = Int.min size (String.length text - pos) in
      match state with
      | Partial continue ->
        feed (continue (`String (String.sub text ~pos ~len))) ~pos:(pos + len) ~i:(i + 1)
      | Done _ | Fail _ -> state)
  and feed_eof = function
    | Partial continue -> continue `Eof
    | (Done _ | Fail _) as state -> state
  in
  parse Angstrom.(Jsonaf.Parser.t <* end_of_input) |> feed ~pos:0 ~i:0 |> state_to_result
;;

let check_written t =
  require_parses "written differently" ~text:(Jsonaf.to_string t) ~expected:t;
  require_parses "written differently for humans" ~text:(Jsonaf.to_string_hum t) ~expected:t
;;

type input = Fragment.t list * char list [@@deriving quickcheck, sexp_of]

let%test_unit "parse" =
  Quickcheck.test
    quickcheck_generator_input
    ~sexp_of:sexp_of_input
    ~shrinker:quickcheck_shrinker_input
    ~f:(fun (fragments, sizes) ->
      let text = Fragment.concat ~words fragments in
      let whole = parse text |> Result.map_error ~f:ignore in
      let pieces = parse_in_pieces text sizes |> Result.map_error ~f:ignore in
      if not (equal_result whole pieces)
      then
        raise_s
          [%message
            "depends on how it is split"
              (text : string)
              (whole : (Jsonaf.t, unit) Result.t)
              (pieces : (Jsonaf.t, unit) Result.t)];
      match whole with
      | Error () -> ignore (Jsonaf.parse_many text : Jsonaf.t list Or_error.t)
      | Ok t ->
        (match Jsonaf.parse_many text with
         | Ok [ t' ] when equal t t' -> ()
         | many ->
           raise_s
             [%message
               "parse_many differs" (text : string) (many : Jsonaf.t list Or_error.t)]);
        ignore (Jsonaf.int t : int option);
        ignore (Jsonaf.float t : float option);
        check_written t)
;;

(* JSON that leaves no doubt about what it means. *)
module Valid = struct
  module Character = struct
    type t =
      | Raw of char
      | Short of char
      | Unicode of char * char * char
    [@@deriving quickcheck, sexp_of]

    let short = [| "\"", "\""; "\\", "\\"; "/", "/"; "b", "\b"; "f", "\012"; "n", "\n"; "r", "\r"; "t", "\t" |]

    (* As written, and what it means. *)
    let render = function
      | Raw (('"' | '\\' | '\000' .. '\031' | '\128' .. '\255') as c) ->
        let c = String.of_char (Char.of_int_exn (Char.to_int 'a' + (Char.to_int c % 26))) in
        c, c
      | Raw c -> String.of_char c, String.of_char c
      | Short c ->
        let written, meaning = short.(Char.to_int c % Array.length short) in
        "\\" ^ written, meaning
      | Unicode (a, b, c) ->
        let code = ((Char.to_int a % 17) lsl 16) lor (Char.to_int b lsl 8) lor Char.to_int c in
        let code = if code >= 0xd800 && code < 0xe000 then code - 0x800 else code in
        let written =
          if code < 0x10000
          then sprintf "\\u%04x" code
          else (
            let v = code - 0x10000 in
            sprintf "\\u%04X\\u%04x" (0xd800 lor (v lsr 10)) (0xdc00 lor (v land 0x3ff)))
        in
        let bytes = Buffer.create 4 in
        Stdlib.Buffer.add_utf_8_uchar bytes (Stdlib.Uchar.of_int code);
        written, Buffer.contents bytes
    ;;
  end

  type string_ = Character.t list [@@deriving quickcheck, sexp_of]

  type t =
    | Null
    | Bool of bool
    | Number of int * char option * int option
    | String of string_
    | Array of char * t list
    | Object of char * (string_ * t) list
  [@@deriving quickcheck, sexp_of]

  let space c = [| ""; " "; "\n"; "\t\r\n "; "        " |].(Char.to_int c % 5)

  let string characters =
    let written, meaning = List.unzip (List.map characters ~f:Character.render) in
    sprintf "\"%s\"" (String.concat written), String.concat meaning
  ;;

  let rec render : t -> string * Jsonaf.t = function
    | Null -> "null", `Null
    | Bool true -> "true", `True
    | Bool false -> "false", `False
    | Number (int, fraction, exponent) ->
      let number =
        Int.to_string int
        ^ Option.value_map fraction ~default:"" ~f:(fun c -> sprintf ".%d" (Char.to_int c))
        ^ Option.value_map exponent ~default:"" ~f:(sprintf "e%+d")
      in
      number, `Number number
    | String characters ->
      let written, meaning = string characters in
      written, `String meaning
    | Array (c, list) ->
      let s = space c in
      let written, meaning = List.unzip (List.map list ~f:render) in
      sprintf "[%s%s%s]" s (String.concat written ~sep:(s ^ "," ^ s)) s, `Array meaning
    | Object (c, fields) ->
      let s = space c in
      let written, meaning =
        List.map fields ~f:(fun (name, value) ->
          let name, name_meaning = string name in
          let value, value_meaning = render value in
          sprintf "%s%s:%s%s" name s s value, (name_meaning, value_meaning))
        |> List.unzip
      in
      sprintf "{%s%s%s}" s (String.concat written ~sep:(s ^ "," ^ s)) s, `Object meaning
  ;;
end

let%test_unit "valid" =
  Quickcheck.test
    Valid.quickcheck_generator
    ~sexp_of:Valid.sexp_of_t
    ~shrinker:Valid.quickcheck_shrinker
    ~f:(fun valid ->
      let text, expected = Valid.render valid in
      require_parses "misunderstood" ~text ~expected;
      check_written expected)
;;
