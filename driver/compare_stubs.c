/* Tells AFL++'s value profiling (afl-fuzz -r) how close comparisons were. Integers come from
   the compiler, see nix/patches/ocaml/, and strings from the runtime's functions, which
   inject.py has the linker redirect to the ones here. */

#define CAML_INTERNALS
#include <stdint.h>
#include <string.h>

#include <caml/mlvalues.h>

/* AFL++'s runtime looks for this. */
const unsigned char __afl_vp_instrumented = 1;
/* Set by afl-fuzz, which may start value profiling later. */
extern unsigned char *__afl_vp_enabled_ptr;
extern void __valueprofile_hook8(uint64_t, uint64_t, uint8_t attributes, uint64_t place);

extern void (*caml_afl_compare_hook)(void *place, intnat left, intnat right);

/* The compiler does not know which values are pointers. Their distance means nothing, and
   depends on when memory was collected. Integers that OCaml tagged are odd. */
static int is_address(intnat x) {
  return (x & 7) == 0 && x >= 1 << 16 && x < (intnat)1 << 47;
}

static void observe_integers(void *place, intnat left, intnat right) {
  if (is_address(left) || is_address(right)) return;
  __valueprofile_hook8(left, right, 0, (uint64_t)place);
}

void dune_fuzz_observe_comparisons(int on) {
  caml_afl_compare_hook = on && *__afl_vp_enabled_ptr ? observe_integers : NULL;
}

/* The first byte is the highest, so that a longer common prefix is a smaller distance. */
static uint64_t word(value s, size_t size, size_t at) {
  uint64_t result = 0;
  if (at < size) memcpy(&result, &Byte(s, at), size - at < 8 ? size - at : 8);
  return __builtin_bswap64(result);
}

/* Every eight bytes and the length count as a comparison of their own. AFL++ has a function
   for strings, but it makes a system call to see whether it may read them. */
static void observe_strings(uint64_t place, value left, value right) {
  size_t left_size = caml_string_length(left), right_size = caml_string_length(right);
  size_t longer = left_size > right_size ? left_size : right_size;
  __valueprofile_hook8(left_size, right_size, 0, place);
  for (size_t at = 0; at < longer && at < 32; at += 8)
    __valueprofile_hook8(word(left, left_size, at), word(right, right_size, at), 0,
                         place + 1 + at / 8);
}

/* No instruction is this long, so the places do not run into each other. */
#define STRINGS(name)                                                                    \
  extern value __real_##name(value, value);                                              \
  value __wrap_##name(value left, value right) {                                         \
    if (caml_afl_compare_hook != NULL)                                                  \
      observe_strings((uint64_t)__builtin_return_address(0) << 3, left, right);          \
    return __real_##name(left, right);                                                   \
  }

STRINGS(caml_string_equal)
STRINGS(caml_string_notequal)
STRINGS(caml_string_compare)
STRINGS(caml_bytes_equal)
STRINGS(caml_bytes_notequal)
STRINGS(caml_bytes_compare)
