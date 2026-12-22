/* Fixed wall clock for one process on macOS: JOT_FAKE_EPOCH=<unix seconds>.
   Covers Python (clock_gettime, time) and SQLite (gettimeofday, time).
   Build: cc -dynamiclib -O1 -o faketime.dylib faketime.c
   Load:  DYLD_INSERT_LIBRARIES=<path>/faketime.dylib (not into SIP-protected binaries) */
#include <stdlib.h>
#include <sys/time.h>
#include <time.h>

static int fake(time_t *t) {
  const char *s = getenv("JOT_FAKE_EPOCH");
  if (!s) return 0;
  *t = (time_t)atoll(s);
  return 1;
}

static int my_clock_gettime(clockid_t c, struct timespec *ts) {
  time_t t;
  if (c == CLOCK_REALTIME && fake(&t)) {
    ts->tv_sec = t;
    ts->tv_nsec = 0;
    return 0;
  }
  return clock_gettime(c, ts);
}

static int my_gettimeofday(struct timeval *tv, void *z) {
  time_t t;
  if (tv && fake(&t)) {
    tv->tv_sec = t;
    tv->tv_usec = 0;
    return 0;
  }
  return gettimeofday(tv, z);
}

static time_t my_time(time_t *o) {
  time_t t;
  if (fake(&t)) {
    if (o) *o = t;
    return t;
  }
  return time(o);
}

#define INTERPOSE(n, o)                                              \
  __attribute__((used, section("__DATA,__interpose"))) static struct { \
    const void *a, *b;                                               \
  } i_##o = {(const void *)n, (const void *)o};
INTERPOSE(my_clock_gettime, clock_gettime)
INTERPOSE(my_gettimeofday, gettimeofday)
INTERPOSE(my_time, time)
