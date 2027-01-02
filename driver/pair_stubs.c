/* Counts pairs of branches that ran one after the other, if DUNE_FUZZ_PAIRS is set. The code for
   it is in nix/patches/ocaml-pairs/, and does nothing until it is given a table. */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* The compiler patch has it too. */
#define PAIRS 65536

/* Weak: only a compiler with that patch has them. */
extern unsigned char *caml_afl_pairs __attribute__((weak));
extern uintptr_t caml_afl_previous __attribute__((weak));
extern unsigned char *__afl_area_ptr;
extern void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop);

/* Where the table starts in AFL++'s map, or 0. */
static uint32_t first;

/* Last, so that branches and states keep their numbers. The map only grows if this is on, as
   afl-fuzz goes through all of it after each run. */
void dune_fuzz_number_pairs(void) {
  const char *setting = getenv("DUNE_FUZZ_PAIRS");
  if (setting == NULL || *setting == '\0' || strcmp(setting, "0") == 0) return;
  if (&caml_afl_pairs == NULL) {
    fprintf(stderr, "dune_fuzz: --pairs needs a fuzzer that was built with pairs = true\n");
    _exit(2);
  }
  uint32_t *numbers = calloc(PAIRS, sizeof *numbers);
  if (numbers == NULL) abort();
  __sanitizer_cov_trace_pc_guard_init(numbers, numbers + PAIRS);
  first = numbers[0];
  if (numbers[PAIRS - 1] != first + PAIRS - 1) abort();
  free(numbers);
}

void dune_fuzz_count_pairs(int on) {
  if (first == 0) return;
  caml_afl_previous = 0;
  caml_afl_pairs = on ? __afl_area_ptr + first : NULL;
}
