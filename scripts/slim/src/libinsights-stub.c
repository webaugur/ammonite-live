/* libinsights-stub.c - Ammonite no-op replacement for libinsights.so.0
 * (Ubuntu Insights telemetry, package libinsights0).
 *
 * gnome-control-center 1:50.3 imports exactly three symbols (nm -D, unversioned):
 *   insights_get_consent_state, insights_set_consent_state, insights_compile
 * Behaviour: consent is always FALSE, setting consent is a silent no-op,
 * and compiling a report returns an error string (caller frees with g_free()).
 * No files are read or written and nothing is uploaded.
 */
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))

typedef enum {
  INSIGHTS_CONSENT_UNKNOWN = -1,
  INSIGHTS_CONSENT_FALSE = 0,
  INSIGHTS_CONSENT_TRUE = 1,
} insights_consent_state;

EXPORT insights_consent_state
insights_get_consent_state(const void *config, const char *source) {
  (void)config; (void)source;
  return INSIGHTS_CONSENT_FALSE;
}

/* Returns NULL on success (as the real library does); nothing is stored. */
EXPORT char *
insights_set_consent_state(const void *config, const char *source, bool state) {
  (void)config; (void)source; (void)state;
  return NULL;
}

EXPORT char *
insights_compile(const void *config, const void *flags, char **out_report) {
  (void)config; (void)flags;
  if (out_report) *out_report = NULL;
  return strdup("Ubuntu Insights is not available on Ammonite");
}
