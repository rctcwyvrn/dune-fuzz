/* Finds what one run leaves behind for the next. Runs an input again and again, and prints the
   coverage counters that differ between the runs, and the state that does: blocks that are
   reachable from the top-level values of any module, and whose contents changed.
   nix/explain-state.py gives both names. */
#define CAML_INTERNALS
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <caml/mlvalues.h>
#include <caml/minor_gc.h>
#include <caml/stack.h>

#define RUNS 24
#define SETTLE 4 /* runs before the ones that are compared, for what is lazy */
#define KEEP 24  /* words copied, to show what changed */

extern unsigned char *__afl_area_ptr;
extern unsigned int __afl_final_loc;

typedef struct {
  value v;
  uint32_t parent; /* 1 + the index of the block that it was reached from, or 0 */
  uint32_t field;  /* of the parent, or of the module */
  value module;
  uint64_t hash;
  uint32_t size;
  value *words;
} block;

/* [slots] is a hash table from addresses to 1 + the index in [b]. */
typedef struct { block *b; size_t n, room; uint32_t *slots; size_t mask; } snapshot;

static FILE *out;

static size_t slot(const snapshot *s, value v) {
  size_t i = ((uint64_t)v >> 3) * 0x9E3779B97F4A7C15u >> 20 & s->mask;
  while (s->slots[i] != 0 && s->b[s->slots[i] - 1].v != v) i = (i + 1) & s->mask;
  return i;
}

static void add(snapshot *s, value v, uint32_t parent, uint32_t field, value module) {
  if (!Is_block(v)) return;
  if (Tag_val(v) == Infix_tag) v -= Infix_offset_val(v);
  size_t i = slot(s, v);
  if (s->slots[i] != 0) return;
  if (s->n * 2 > s->mask) {
    size_t slots = (s->mask + 1) * 2;
    free(s->slots);
    s->slots = calloc(slots, sizeof *s->slots);
    s->mask = slots - 1;
    for (size_t k = 0; k < s->n; k++) s->slots[slot(s, s->b[k].v)] = k + 1;
    i = slot(s, v);
  }
  if (s->n == s->room) s->b = realloc(s->b, (s->room = s->room * 2 + 1024) * sizeof *s->b);
  s->b[s->n] = (block){.v = v, .parent = parent, .field = field, .module = module};
  s->slots[i] = ++s->n;
}

static snapshot take(void) {
  caml_minor_collection(); /* so that nothing moves from here on */
  snapshot s = {.mask = (1 << 16) - 1};
  s.slots = calloc(s.mask + 1, sizeof *s.slots);
  for (int i = 0; caml_globals[i] != 0; i++)
    for (value *glob = caml_globals[i]; *glob != 0; glob++)
      for (uintnat j = 0; j < Wosize_val(*glob); j++) add(&s, Field(*glob, j), 0, j, *glob);
  for (size_t k = 0; k < s.n; k++) {
    value v = s.b[k].v;
    tag_t tag = Tag_val(v);
    uintnat size = Wosize_val(v), first = 0;
    if (tag == Cont_tag) continue;
    if (tag == Closure_tag) first = Start_env_closinfo(Closinfo_val(v));
    uint64_t h = 1469598103934665603u;
    for (uintnat j = first; j < size; j++) h = (h ^ (uint64_t)Field(v, j)) * 1099511628211u, h ^= h >> 29;
    s.b[k].hash = h;
    s.b[k].size = size;
    if (size <= KEEP) {
      s.b[k].words = malloc((size + 1) * sizeof(value));
      memcpy(s.b[k].words, (void *)v, size * sizeof(value));
    }
    if (tag < No_scan_tag)
      for (uintnat j = first; j < size; j++) add(&s, Field(v, j), k + 1, j, 0);
  }
  return s;
}

static void path(const snapshot *s, size_t k) {
  if (s->b[k].parent == 0)
    fprintf(out, "@%lx.%u", (long)((char *)s->b[k].module - (char *)caml_globals), s->b[k].field);
  else {
    path(s, s->b[k].parent - 1);
    fprintf(out, ".%u", s->b[k].field);
  }
}

static void word(value v) {
  if (Is_long(v)) fprintf(out, "%ld", (long)Long_val(v)); else fprintf(out, "*");
}

static void compare_state(const snapshot *old, const snapshot *new) {
  for (size_t k = 0; k < new->n; k++) {
    const block *now = &new->b[k];
    uint32_t o = old->slots[slot(old, now->v)];
    if (o == 0) continue;
    const block *before = &old->b[o - 1];
    if (before->hash == now->hash || before->size != now->size) continue;
    fprintf(out, "CHANGED ");
    path(new, k);
    if (now->words && Tag_val(now->v) < No_scan_tag)
      for (uint32_t j = 0; j < now->size; j++)
        if (before->words[j] != now->words[j]) {
          fprintf(out, " [%u] ", j);
          word(before->words[j]);
          fprintf(out, "->");
          word(now->words[j]);
        }
    fprintf(out, "\n");
  }
}

static void discard(snapshot *s) {
  for (size_t k = 0; k < s->n; k++) free(s->b[k].words);
  free(s->b);
  free(s->slots);
}

/* AFL++ only sees which of these ranges a count is in. */
static unsigned char range(unsigned char count) {
  return count < 3 ? count : count < 4 ? 3 : count < 8 ? 4 : count < 16 ? 5
       : count < 32 ? 6 : count < 128 ? 7 : 8;
}

void dune_fuzz_check_state(FILE *file, void (*run)(const unsigned char *, size_t),
                           const unsigned char *data, size_t size) {
  size_t n = __afl_final_loc + 1;
  unsigned char *map = calloc(n, 1), *first = calloc(n, 1), *varies = calloc(n, 1);
  snapshot old, new;
  if (map == NULL || first == NULL || varies == NULL) abort();
  out = file;
  __afl_area_ptr = map;
  for (int i = 0; i < RUNS; i++) {
    memset(map, 0, n);
    run(data, size);
    for (size_t k = 0; k < n; k++)
      if (i == SETTLE) first[k] = range(map[k]);
      else if (i > SETTLE && range(map[k]) != first[k]) varies[k] = 1;
    if (i == RUNS - 2) old = take();
  }
  new = take();
  /* Counter K belongs to guard K - 5, see driver_stubs.c. */
  for (size_t k = 5; k < n; k++)
    if (varies[k]) fprintf(out, "VARIES %zu\n", k - 5);
  compare_state(&old, &new);
  fflush(out);
  discard(&old);
  discard(&new);
  free(first);
  free(varies);
  /* [map] stays: the counters still point there. */
}
