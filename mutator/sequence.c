/* AFL++ custom mutator for properties that take a list of operations.

   An input is a head, which drives everything but the operations, followed by records: a
   marker and then the bytes that one operation is generated from. The same format is read
   by nix/patches/splittable_random.patch. A mutation either rearranges whole records or
   changes bytes within one, and leaves the other records as they are. AFL++'s own mutations
   run as well; since there are no lengths, they damage one record at most. */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define MARKER0 0x5a
#define MARKER1 0xa5
#define MAX_RECORDS 1024
#define MAX_NEW_PAYLOAD 16
/* Without a limit, inputs grow to a thousand operations, most of which do nothing, and
   everything slows down. DUNE_FUZZ_MAX_OPERATIONS changes it. */
#define DEFAULT_LIMIT 64

typedef struct {
  const uint8_t *data;
  size_t size;
} span;

typedef struct {
  span head;
  span records[MAX_RECORDS];
  size_t count;
} sequence;

typedef struct {
  uint64_t random;
  size_t limit;
  sequence current, other;
  /* Changed payloads, and the result. */
  uint8_t *arena, *out;
  size_t arena_size, arena_used, out_size;
} mutator;

static uint64_t next_random(mutator *m) {
  uint64_t z = (m->random += 0x9e3779b97f4a7c15u);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9u;
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebu;
  return z ^ (z >> 31);
}

static size_t below(mutator *m, size_t limit) {
  return next_random(m) % limit;
}

/* The first marker at or after [from], or [size]. */
static size_t find_marker(const uint8_t *data, size_t size, size_t from) {
  for (size_t i = from; i + 1 < size; i++)
    if (data[i] == MARKER0 && data[i + 1] == MARKER1) return i;
  return size;
}

static void parse(sequence *s, const uint8_t *data, size_t size) {
  size_t mark = find_marker(data, size, 0);
  s->head = (span){data, mark};
  s->count = 0;
  while (mark < size && s->count < MAX_RECORDS) {
    size_t start = mark + 2;
    mark = find_marker(data, size, start);
    s->records[s->count++] = (span){data + start, mark - start};
  }
}

static uint8_t *allocate(mutator *m, size_t size) {
  if (m->arena_used + size > m->arena_size) return NULL;
  uint8_t *result = m->arena + m->arena_used;
  m->arena_used += size;
  return result;
}

/* Opens a gap of [n] records at [at]. */
static int make_room(mutator *m, sequence *s, size_t at, size_t n) {
  if (s->count + n > m->limit) return 0;
  memmove(s->records + at + n, s->records + at, (s->count - at) * sizeof(span));
  s->count += n;
  return 1;
}

static void remove_records(sequence *s, size_t at, size_t n) {
  memmove(s->records + at, s->records + at + n, (s->count - at - n) * sizeof(span));
  s->count -= n;
}

static void insert_new(mutator *m, sequence *s) {
  size_t size = 1 + below(m, MAX_NEW_PAYLOAD);
  uint8_t *data = allocate(m, size);
  size_t at = below(m, s->count + 1);
  if (data == NULL || !make_room(m, s, at, 1)) return;
  for (size_t i = 0; i < size; i++) data[i] = next_random(m);
  s->records[at] = (span){data, size};
}

/* A few records in a row, mostly just one. */
static size_t some(mutator *m, size_t limit) {
  size_t n = 1;
  while (n < limit && below(m, 3) == 0) n++;
  return n;
}

static void copy_within(mutator *m, sequence *s) {
  size_t from = below(m, s->count), n = some(m, s->count - from);
  span copied[MAX_RECORDS];
  memcpy(copied, s->records + from, n * sizeof(span));
  size_t at = below(m, s->count + 1);
  if (make_room(m, s, at, n)) memcpy(s->records + at, copied, n * sizeof(span));
}

static void move(mutator *m, sequence *s) {
  size_t from = below(m, s->count);
  span moved = s->records[from];
  remove_records(s, from, 1);
  size_t at = below(m, s->count + 1);
  if (make_room(m, s, at, 1)) s->records[at] = moved;
}

static void swap(mutator *m, sequence *s) {
  size_t i = below(m, s->count), j = below(m, s->count);
  span record = s->records[i];
  s->records[i] = s->records[j];
  s->records[j] = record;
}

/* Replace a run of records with one from another input. Both are as long on average, so
   that this does not make inputs grow. */
static void splice(mutator *m, sequence *s) {
  if (m->other.count == 0) return;
  size_t from = below(m, m->other.count), at = below(m, s->count);
  size_t n = some(m, m->other.count - from);
  remove_records(s, at, some(m, s->count - at));
  if (make_room(m, s, at, n))
    memcpy(s->records + at, m->other.records + from, n * sizeof(span));
}

/* The start of this input and the end of another. */
static void cross_over(mutator *m, sequence *s) {
  if (m->other.count == 0) return;
  size_t at = below(m, s->count + 1), from = below(m, m->other.count + 1);
  size_t n = m->other.count - from;
  if (at + n > m->limit) return;
  memcpy(s->records + at, m->other.records + from, n * sizeof(span));
  s->count = at + n;
}

static void change_bytes(mutator *m, span *payload) {
  size_t size = payload->size;
  uint8_t *data = allocate(m, size + 1);
  if (data == NULL) return;
  if (size > 0) memcpy(data, payload->data, size);
  size_t i = size > 0 ? below(m, size) : 0;
  switch (size > 0 ? below(m, 7) : 0) {
    case 0: /* insert */
      i = below(m, size + 1);
      memmove(data + i + 1, data + i, size - i);
      data[i] = next_random(m);
      size++;
      break;
    case 1: /* delete */
      memmove(data + i, data + i + 1, size - i - 1);
      size--;
      break;
    case 2:
      data[i] ^= 1u << below(m, 8);
      break;
    case 3:
      data[i] += 1 + below(m, 16);
      break;
    case 4:
      data[i] -= 1 + below(m, 16);
      break;
    case 5: {
      static const uint8_t interesting[] = {0, 1, 0x7f, 0x80, 0xff};
      data[i] = interesting[below(m, sizeof interesting)];
      break;
    }
    default:
      data[i] = next_random(m);
  }
  for (size_t mark; (mark = find_marker(data, size, 0)) < size;) data[mark + 1]--;
  *payload = (span){data, size};
}

static void mutate(mutator *m, sequence *s) {
  if (s->count == 0) {
    insert_new(m, s);
    return;
  }
  switch (below(m, 16)) {
    case 0: case 1: insert_new(m, s); break;
    case 2: case 3: {
      size_t at = below(m, s->count);
      remove_records(s, at, some(m, s->count - at));
      break;
    }
    case 4: { /* long inputs are slow, and most of their operations do nothing */
      size_t at = below(m, s->count);
      remove_records(s, at, 1 + below(m, s->count - at));
      break;
    }
    case 5: copy_within(m, s); break;
    case 6: move(m, s); break;
    case 7: swap(m, s); break;
    case 8: splice(m, s); break;
    case 9: cross_over(m, s); break;
    case 10: change_bytes(m, &s->head); break;
    default: change_bytes(m, &s->records[below(m, s->count)]);
  }
}

static size_t append(uint8_t *out, size_t used, span bytes) {
  if (bytes.size > 0) memcpy(out + used, bytes.data, bytes.size);
  return used + bytes.size;
}

void *afl_custom_init(void *afl, unsigned int seed) {
  (void)afl;
  mutator *m = calloc(1, sizeof *m);
  if (m == NULL) return NULL;
  m->random = seed;
  const char *limit = getenv("DUNE_FUZZ_MAX_OPERATIONS");
  m->limit = limit == NULL ? DEFAULT_LIMIT : strtoul(limit, NULL, 10);
  if (m->limit < 1 || m->limit > MAX_RECORDS) m->limit = MAX_RECORDS;
  return m;
}

void afl_custom_deinit(void *data) {
  mutator *m = data;
  free(m->arena);
  free(m->out);
  free(m);
}

size_t afl_custom_fuzz(void *data, uint8_t *buf, size_t size, uint8_t **out,
                       uint8_t *add_buf, size_t add_size, size_t max_size) {
  mutator *m = data;
  if (m->out_size < max_size) {
    free(m->out);
    free(m->arena);
    m->out = malloc(max_size);
    m->arena_size = 2 * max_size + 1024;
    m->arena = malloc(m->arena_size);
    if (m->out == NULL || m->arena == NULL) abort();
    m->out_size = max_size;
  }
  m->arena_used = 0;
  sequence *s = &m->current;
  parse(s, buf, size);
  if (s->count > m->limit) s->count = m->limit;
  parse(&m->other, add_buf, add_buf == NULL ? 0 : add_size);
  for (size_t n = (size_t)1 << below(m, 4); n > 0; n--) mutate(m, s);

  /* The head picks the size of what is generated, so there has to be one. */
  static const uint8_t default_head = 0;
  if (s->head.size == 0) s->head = (span){&default_head, 1};
  if (s->head.size > max_size) return 0;
  size_t used = append(m->out, 0, s->head);
  for (size_t i = 0; i < s->count; i++) {
    static const uint8_t marker[] = {MARKER0, MARKER1};
    if (used + 2 + s->records[i].size > max_size) break;
    used = append(m->out, used, (span){marker, 2});
    used = append(m->out, used, s->records[i]);
  }
  *out = m->out;
  return used;
}

/* For -Jd and the statistics: how many operations an input has. */
unsigned char afl_custom_describe_state(void *data, const unsigned char *buf, size_t size,
                                        unsigned int *ops, unsigned int *state_id) {
  mutator *m = data;
  (void)state_id;
  parse(&m->other, buf, size);
  *ops = m->other.count;
  return 1;
}

/* For -Jb: where each operation starts, and the last one ends. */
unsigned int afl_custom_describe_state_ops(void *data, const unsigned char *buf,
                                           size_t size, unsigned int *offsets,
                                           unsigned int max_ops) {
  mutator *m = data;
  parse(&m->other, buf, size);
  for (size_t i = 0; i < m->other.count && i < max_ops; i++)
    offsets[i] = m->other.records[i].data - buf - 2;
  if (m->other.count < max_ops) offsets[m->other.count] = size;
  return m->other.count;
}
