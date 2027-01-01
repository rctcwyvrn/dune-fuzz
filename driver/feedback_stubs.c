/* Lets a harness say which state its target is in. A state that was not seen before counts as
   new coverage. */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <caml/mlvalues.h>

/* tests/check.sh has it too. */
#define SLOTS 4096

extern unsigned char *caml_afl_area_ptr;
extern void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop);

static uint32_t slots[SLOTS];
static int enabled;

/* After the guards of the code, so that those keep their numbers. */
void dune_fuzz_number_states(void) {
  const char *setting = getenv("DUNE_FUZZ_STATES");
  enabled = setting == NULL || strcmp(setting, "0") != 0;
  __sanitizer_cov_trace_pc_guard_init(slots, slots + SLOTS);
}

/* Harnesses declare this one as an external. Not how often: repeating a state is no progress. */
value dune_fuzz_report_state(value state) {
  if (enabled) caml_afl_area_ptr[slots[(uintnat)Long_val(state) % SLOTS]] = 1;
  return Val_unit;
}
