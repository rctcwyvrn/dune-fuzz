/* Glue between the OCaml runtime, ppx_inline_test and AFL++. */

#define _GNU_SOURCE
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

#define RUNS_PER_PROCESS 100000

/* Where counters go while no property runs. */
static unsigned char *ignored_counters;

extern unsigned char *caml_afl_area_ptr;
/* The guards of all modules, see runtime/afl.c. Weak: there may be none. */
extern uint32_t __start_caml_afl_guards[] __attribute__((weak));
extern uint32_t __stop_caml_afl_guards[] __attribute__((weak));
extern void (*caml_atfork_hook)(void);

/* From afl-compiler-rt.o. */
extern unsigned char *__afl_area_ptr;
extern unsigned int *__afl_fuzz_len;
extern unsigned char *__afl_fuzz_ptr;
extern unsigned int __afl_connected;
extern unsigned int __afl_final_loc;
extern void __sanitizer_cov_trace_pc_guard_init(uint32_t *start, uint32_t *stop);
extern void __afl_manual_init(void);
extern int __afl_persistent_loop(unsigned int);
/* Take inputs from shared memory instead of stdin. */
int __afl_sharedmem_fuzzing = 1;
/* afl-fuzz looks for these in the executable: we start the fork server ourselves, once the
   target has been reached, and run many inputs per process. */
__attribute__((used)) static const char deferred[] = "##SIG_AFL_DEFER_FORKSRV##";
__attribute__((used)) static const char persistent[] = "##SIG_AFL_PERSISTENT##";

extern int __real_main(int argc, char **argv);

/* The library whose tests to run. Defined by the generated executable. */
extern const char dune_fuzz_library[];

/* Only find out whether the target takes a sequence of operations. */
static int probing = 0;
/* Saved inputs to replay. */
static int input_count = 0;
/* Look for state that the runs of a saved input leave behind. */
static int checking_state = 0;
static char **inputs;
/* The coverage map that afl-fuzz shares with us, if it started us. */
static char *afl_map = NULL;
static int listing = 0;
/* Which of the quickcheck calls made at the target's location to fuzz, from 1. */
static int occurrence = 1;
static int real_stdout, real_stderr;

static void usage(FILE *out, const char *name) {
  fprintf(out,
          "usage: %s --list\n"
          "       afl-fuzz [flags] -- %s --target=FILE:LINE[#N]\n"
          "       %s --target=FILE:LINE[#N] INPUT...   replay saved inputs\n"
          "       %s --target=FILE:LINE[#N] --state INPUT...   find what differs between runs\n"
          "       %s --target=FILE:LINE[#N] --takes-sequence   exit with 0 if it does\n"
          "\n"
          "--list prints the targets. #N is the Nth quickcheck call at that line.\n",
          name, name, name, name, name);
}

static void silence(int fd) {
  int null = open("/dev/null", O_WRONLY | O_CLOEXEC);
  if (null < 0 || dup2(null, fd) < 0) {
    perror("dune_fuzz: /dev/null");
    _exit(2);
  }
  close(null);
}

static int run_tests(char *exe, char *location) {
  char *argv[] = {exe, "inline-test-runner", (char *)dune_fuzz_library,
                  "-drop-tag", "js-only", "-drop-tag", "wasm-only",
                  "-only-test", location, NULL};
  int argc = 9;
  if (location == NULL) {
    argc = 7;
    argv[argc] = NULL;
  }
  return __real_main(argc, argv);
}

/* From feedback_stubs.c. */
extern void dune_fuzz_number_states(void);
/* From pair_stubs.c. */
extern void dune_fuzz_number_pairs(void);
extern void dune_fuzz_count_pairs(int on);

/* Gives guard N the index N + 5 in the coverage map, and makes the map just large enough.
   Before main, like in programs that clang instruments: AFL++'s own constructor, which has
   no priority and so comes later, refuses new guards from then on. */
__attribute__((constructor(1000))) static void number_guards(void) {
  __sanitizer_cov_trace_pc_guard_init(__start_caml_afl_guards, __stop_caml_afl_guards);
  dune_fuzz_number_states();
  dune_fuzz_number_pairs();
  ignored_counters = calloc(__afl_final_loc + 1, 1);
  if (ignored_counters == NULL) abort();
  caml_afl_area_ptr = ignored_counters;
}

/* Linked with --wrap=main. ppx_inline_test reads its options from Sys.argv while
   modules initialise, so they must be in place before OCaml starts. */
int __wrap_main(int argc, char **argv) {
  static const char flag[] = "--target=";
  real_stdout = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3);
  real_stderr = fcntl(STDERR_FILENO, F_DUPFD_CLOEXEC, 3);
  /* With this variable set, the OCaml runtime takes us for a program without a driver. */
  afl_map = getenv("__AFL_SHM_ID");
  if (afl_map != NULL) {
    afl_map = strdup(afl_map);
    unsetenv("__AFL_SHM_ID");
  }
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--list") == 0) {
      listing = 1;
      silence(STDOUT_FILENO);
      silence(STDERR_FILENO);
      return run_tests(argv[0], NULL);
    }
    if (strcmp(argv[i], "--help") == 0) {
      usage(stdout, argv[0]);
      return 0;
    }
    if (strncmp(argv[i], flag, sizeof flag - 1) == 0) {
      char *location = argv[i] + sizeof flag - 1;
      char *number = strrchr(location, '#');
      if (number != NULL) {
        *number = '\0';
        occurrence = atoi(number + 1);
      }
      inputs = argv + i + 1;
      input_count = argc - i - 1;
      probing = input_count == 1 && strcmp(inputs[0], "--takes-sequence") == 0;
      checking_state = input_count > 1 && strcmp(inputs[0], "--state") == 0;
      if (checking_state) {
        inputs++;
        input_count--;
      }
      if (input_count == 0 && afl_map == NULL) break;
      return run_tests(argv[0], location);
    }
  }
  usage(stderr, argv[0]);
  return 2;
}

value dune_fuzz_listing(value unit) {
  (void)unit;
  return Val_bool(listing);
}

value dune_fuzz_probing(value unit) {
  (void)unit;
  return Val_bool(probing);
}

value dune_fuzz_occurrence(value unit) {
  (void)unit;
  return Val_int(occurrence);
}

value dune_fuzz_print_target(value line) {
  dprintf(real_stdout, "%s\n", String_val(line));
  return Val_unit;
}

static int output_is_captured(void) {
  struct stat now, before;
  return fstat(STDOUT_FILENO, &now) == 0 && fstat(real_stdout, &before) == 0 &&
         S_ISREG(now.st_mode) &&
         (now.st_dev != before.st_dev || now.st_ino != before.st_ino);
}

/* For when we exit without returning to ppx_expect, which would have removed its file. */
static void remove_capture_file(void) {
  char path[PATH_MAX];
  ssize_t length = readlink("/proc/self/fd/1", path, sizeof path - 1);
  if (length > 0) {
    path[length] = '\0';
    unlink(path);
  }
}

value dune_fuzz_exit_now(value code) {
  if (output_is_captured()) remove_capture_file();
  _exit(Int_val(code));
}

/* From compare_stubs.c. */
extern void dune_fuzz_observe_comparisons(int on);

value dune_fuzz_set_coverage(value on) {
  dune_fuzz_observe_comparisons(Bool_val(on));
  dune_fuzz_count_pairs(Bool_val(on));
  caml_afl_area_ptr = Bool_val(on) ? __afl_area_ptr : ignored_counters;
  return Val_unit;
}

/* Properties may read back what they print, so ppx_expect's capture has to stay in place.
   Nothing older than the current run is read again, so give its disk space back. */
static void trim_captured_output(void) {
  static off_t trimmed = 0;
  off_t size = lseek(STDOUT_FILENO, 0, SEEK_CUR);
  if (size - trimmed > 16 * 1024 * 1024) {
    fallocate(STDOUT_FILENO, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, 0, size);
    trimmed = size;
  }
}

static int captured;
static value run_one = Val_unit;

static void run_input(const unsigned char *data, size_t size) {
  if (captured) trim_captured_output();
  value bytes = caml_alloc_initialized_string(size, (const char *)data);
  value ok = caml_callback_exn(run_one, bytes);
  /* The OCaml side has already printed the failure. Aborting makes afl-fuzz save the
     input. */
  if (Is_exception_result(ok) || !Bool_val(ok)) abort();
}

/* From state_stubs.c. */
extern void dune_fuzz_check_state(FILE *, void (*)(const unsigned char *, size_t),
                                  const unsigned char *, size_t);

static void replay(const char *path) {
  FILE *file = fopen(path, "rb");
  if (file == NULL) {
    perror(path);
    exit(2);
  }
  unsigned char *data = NULL;
  size_t size = 0, room = 0, got;
  do {
    if (size == room) data = realloc(data, room = room * 2 + 4096);
    if (data == NULL) abort();
    got = fread(data + size, 1, room - size, file);
    size += got;
  } while (got > 0);
  fclose(file);
  fprintf(stderr, "running %s\n", path);
  if (checking_state)
    dune_fuzz_check_state(stderr, run_input, data, size);
  else
    run_input(data, size);
  free(data);
}

/* ppx_expect writes the captured output through one descriptor and reads it back through
   another. Processes that come from the same fork server share the positions in the file,
   but each expects to find them where they were when it was forked. */
static struct { int fd; off_t position; } capture[16];
static size_t capture_count = 0;

static void save_capture_positions(void) {
  struct stat file, other;
  if (!captured || fstat(STDOUT_FILENO, &file) != 0) return;
  for (int fd = 0; fd < 1024 && capture_count < 16; fd++) {
    if (fstat(fd, &other) == 0 && other.st_dev == file.st_dev &&
        other.st_ino == file.st_ino) {
      capture[capture_count].fd = fd;
      capture[capture_count++].position = lseek(fd, 0, SEEK_CUR);
    }
  }
}

static void after_fork(void) {
  for (size_t i = 0; i < capture_count; i++)
    lseek(capture[i].fd, capture[i].position, SEEK_SET);
  /* It differs with and without systhreads, so look it up now. */
  caml_atfork_hook();
}

/* The first run also initialises what is lazy, which would look like coverage of the
   input. Whether the property holds does not matter here. */
static void warm_up(void) {
  silence(STDERR_FILENO);
  caml_callback_exn(run_one, caml_alloc_initialized_string(0, ""));
  dup2(real_stderr, STDERR_FILENO);
}

static void fuzz(void) {
  setenv("__AFL_SHM_ID", afl_map, 1);
  warm_up();
  save_capture_positions();
  pthread_atfork(NULL, NULL, after_fork);
  __afl_manual_init();
  if (!__afl_connected) { /* a tool that starts a process per input */
    replay("/dev/stdin");
    return;
  }
  while (__afl_persistent_loop(RUNS_PER_PROCESS))
    run_input(__afl_fuzz_ptr, *__afl_fuzz_len);
}

value dune_fuzz_start(value f) {
  CAMLparam1(f);
  run_one = f;
  caml_register_generational_global_root(&run_one);
  /* ppx_expect captures both streams, but failures go to stderr. */
  captured = output_is_captured();
  if (captured) {
    remove_capture_file();
  } else {
    silence(STDOUT_FILENO);
  }
  dup2(real_stderr, STDERR_FILENO);
  if (input_count > 0)
    for (int i = 0; i < input_count; i++) replay(inputs[i]);
  else
    fuzz();
  /* Not exit: ppx_expect would compare the output of a test that we cut short. */
  _exit(0);
  CAMLreturn(Val_unit);
}
