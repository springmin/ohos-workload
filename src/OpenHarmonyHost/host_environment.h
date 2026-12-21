// OpenHarmony runtime environment contract for the native host. See host_environment.c.
#ifndef OPENHARMONY_HOST_ENVIRONMENT_H
#define OPENHARMONY_HOST_ENVIRONMENT_H

#include <stddef.h>

// Extracts one string value from the flat context JSON emitted by the ArkTS shell.
// Returns 1 when the key exists with a non-empty string value, otherwise 0 and out[0] = '\0'.
int OhosHostJsonString(const char* json, const char* key, char* out, size_t out_size);

// Applies the sandbox environment (HOME, TMPDIR, XDG_*, LANG) from the shell context JSON.
// Requires filesDir, cacheDir, tempDir and locale as absolute, non-empty strings. Returns 0 on
// success and -1 with a one-line diagnostic in status_line on failure.
int OhosHostApplyEnvironmentPolicy(const char* caller, const char* context_json,
                                   char* status_line, size_t status_size);

// Applies the sandbox environment from the OHOS_HOST_APP_CONTEXT environment variable. Used by
// the one-shot run_app route when a context was published out of band. Returns -1 when the
// variable is absent or the context is invalid.
int OhosHostApplyEnvironmentPolicyFromEnv(const char* caller, char* status_line,
                                          size_t status_size);

// Resolves the extracted sandbox ICU data directory (<filesDir>/icu) when it contains an
// icudt*.dat file. Returns 1 and fills out (with a trailing '/') when found, 0 otherwise.
int OhosHostResolveIcuDataDir(const char* context_json, char* out, size_t out_size);

// Resolves the extracted sandbox time-zone directory (<filesDir>/tzdata) when it contains
// at least one readable TZif zone (UTC or Etc/UTC). Returns 1 and fills out without a trailing
// slash when found, 0 otherwise.
int OhosHostResolveTzDataDir(const char* context_json, char* out, size_t out_size);

#endif
