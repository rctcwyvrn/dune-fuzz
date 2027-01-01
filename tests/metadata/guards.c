/* Stands in for the driver: numbers the guards, and writes how often each was passed. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

extern unsigned char *caml_afl_area_ptr;
extern uint32_t __start_caml_afl_guards[], __stop_caml_afl_guards[];

static unsigned char *map;

static void report(void) {
  size_t count = __stop_caml_afl_guards - __start_caml_afl_guards;
  FILE *file = fopen("hits", "w");
  if (file == NULL) abort();
  for (size_t i = 0; i < count; i++) fprintf(file, "%d\n", map[i + 1]);
  fclose(file);
}

__attribute__((constructor)) static void number(void) {
  uint32_t next = 1;
  for (uint32_t *guard = __start_caml_afl_guards; guard < __stop_caml_afl_guards; guard++)
    *guard = next++;
  map = calloc(next, 1);
  if (map == NULL) abort();
  caml_afl_area_ptr = map;
  atexit(report);
}
