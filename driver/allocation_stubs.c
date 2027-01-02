/* Notices runs that ask for far more memory than their input explains: one allocation that is too
   large, which is refused, or too many of them, which is seen at the end of the run. */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include <caml/mlvalues.h>

/* From the runtime, where no header has it. */
extern double caml_gc_minor_words_unboxed(void);

#define MIB ((size_t)1 << 20)
/* Of bytes for each byte of the input, on top of the limit in total. */
#define PER_INPUT_BYTE 4096
/* The minor heap has blocks of up to 256 words. They get here too if they survive, which depends
   on when memory is collected, so only what is larger counts: it never was in the minor heap. */
#define NEVER_MINOR 2200

/* Healthy runs of fifteen harness targets took at most 1 MiB at once, and 72 MB in total. */
static size_t at_once = 64 * MIB, in_total = 512 * MIB;
static int print;

static int running, refused;
static size_t largest, large;
static double minor_words;

static size_t limit(const char *name, size_t otherwise) {
  const char *setting = getenv(name);
  if (setting == NULL) return otherwise;
  size_t mib = strtoul(setting, NULL, 10);
  return mib == 0 ? SIZE_MAX / 2 : mib * MIB;
}

__attribute__((constructor)) static void read_settings(void) {
  at_once = limit("DUNE_FUZZ_MAX_ALLOCATION", at_once);
  in_total = limit("DUNE_FUZZ_MAX_ALLOCATED", in_total);
  print = getenv("DUNE_FUZZ_PRINT_ALLOCATION") != NULL;
}

/* Whether a run may have that much. OCaml raises Out_of_memory if not. */
static int allow(size_t size) {
  if (!running || size <= NEVER_MINOR) return 1;
  if (size > largest) largest = size;
  if (size > at_once) {
    refused = 1;
    return 0;
  }
  large += size;
  return 1;
}

/* inject.py has the linker redirect these. Large blocks of OCaml's heap, bigarrays and what C
   stubs ask for all come from here. */
extern void *__real_malloc(size_t);
extern void *__real_calloc(size_t, size_t);
extern void *__real_realloc(void *, size_t);

void *__wrap_malloc(size_t size) { return allow(size) ? __real_malloc(size) : NULL; }

void *__wrap_calloc(size_t count, size_t size) {
  size_t all;
  if (__builtin_mul_overflow(count, size, &all)) return NULL;
  return allow(all) ? __real_calloc(count, size) : NULL;
}

void *__wrap_realloc(void *old, size_t size) {
  return allow(size) ? __real_realloc(old, size) : NULL;
}

/* Neither this nor the next may be [@@noalloc]: the runtime would not know how full the minor
   heap is. */
value dune_fuzz_count_allocation(value unit) {
  (void)unit;
  refused = 0;
  largest = large = 0;
  minor_words = caml_gc_minor_words_unboxed();
  running = 1;
  return Val_unit;
}

/* 0 if all is well, 1 if an allocation was refused, 2 if there was too much in total. */
value dune_fuzz_judge_allocation(value input_size) {
  running = 0;
  size_t total = large + (size_t)((caml_gc_minor_words_unboxed() - minor_words) * sizeof(value));
  if (print)
    fprintf(stderr, "allocated %zu bytes, %zu at once, for an input of %ld\n", total, largest,
            Long_val(input_size));
  if (refused) return Val_int(1);
  return Val_int(total > in_total + (size_t)Long_val(input_size) * PER_INPUT_BYTE ? 2 : 0);
}
