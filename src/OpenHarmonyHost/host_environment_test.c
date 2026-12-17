// Off-device unit tests for the host environment helper (P0-1).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "host_environment.h"

static int g_checks = 0;
static int g_failures = 0;

static void Check(int ok, const char* label) {
    g_checks++;
    if (ok) {
        printf("[PASS] %s\n", label);
    } else {
        g_failures++;
        printf("[FAIL] %s\n", label);
    }
}

static void UnsetEnv(const char* name) {
    unsetenv(name);
}

static int Eq(const char* actual, const char* expected) {
    return actual != NULL && strcmp(actual, expected) == 0;
}

int main(void) {
    char out[256];
    char status[1024];

    // JSON extraction is flat string extraction; rejected keys/values leave out empty.
    Check(!OhosHostJsonString(NULL, "filesDir", out, sizeof(out)) && out[0] == '\0',
          "json: NULL source rejected");
    Check(!OhosHostJsonString("{\"filesDir\":\"\"}", "filesDir", out, sizeof(out)),
          "json: empty value rejected");
    Check(OhosHostJsonString("{\"a\":1,\"filesDir\":\"\\/data\\/files\",\"n\":12}", "filesDir", out,
                             sizeof(out)) &&
              Eq(out, "/data/files"),
          "json: escapes and preceding numeric fields handled");
    Check(OhosHostJsonString("{\"filesDir\":\n\"x\"}", "filesDir", out, sizeof(out)) &&
              Eq(out, "x"),
          "json: whitespace before value is tolerated");

    UnsetEnv("HOME");
    UnsetEnv("TMPDIR");
    UnsetEnv("XDG_DATA_HOME");
    UnsetEnv("XDG_CONFIG_HOME");
    UnsetEnv("XDG_CACHE_HOME");
    UnsetEnv("LANG");

    const char* full =
        "{\"appDir\":\"/data/app\",\"filesDir\":\"/data/storage/el2/base/files\","
        "\"cacheDir\":\"/data/storage/el2/base/cache\","
        "\"tempDir\":\"/data/storage/el2/base/tmp\",\"locale\":\"zh-Hans-CN\"}";
    Check(OhosHostApplyEnvironmentPolicy("start_app", full, status, sizeof(status)) == 0,
          "apply: full context succeeds");
    Check(Eq(getenv("HOME"), "/data/storage/el2/base/files"), "apply: HOME=filesDir");
    Check(Eq(getenv("TMPDIR"), "/data/storage/el2/base/tmp"), "apply: TMPDIR=tempDir");
    Check(Eq(getenv("XDG_DATA_HOME"), "/data/storage/el2/base/files/.local/share"),
          "apply: XDG_DATA_HOME=filesDir/.local/share");
    Check(Eq(getenv("XDG_CONFIG_HOME"), "/data/storage/el2/base/files/.config"),
          "apply: XDG_CONFIG_HOME=filesDir/.config");
    Check(Eq(getenv("XDG_CACHE_HOME"), "/data/storage/el2/base/cache"),
          "apply: XDG_CACHE_HOME=cacheDir");
    Check(Eq(getenv("LANG"), "zh-Hans-CN"), "apply: LANG=locale");
    Check(strstr(status, "LANG=zh-Hans-CN") != NULL, "apply: status records the applied locale");

    Check(OhosHostApplyEnvironmentPolicy("start_app", "{}", status, sizeof(status)) == -1,
          "reject: empty context rejected");
    Check(strstr(status, "missing-filesDir") != NULL, "reject: names missing filesDir");

    const char* missing_temp =
        "{\"filesDir\":\"/f\",\"cacheDir\":\"/c\",\"locale\":\"en-US\"}";
    Check(OhosHostApplyEnvironmentPolicy("start_app", missing_temp, status, sizeof(status)) == -1 &&
              strstr(status, "missing-tempDir") != NULL,
          "reject: missing tempDir named");

    const char* missing_locale =
        "{\"filesDir\":\"/f\",\"cacheDir\":\"/c\",\"tempDir\":\"/t\"}";
    Check(OhosHostApplyEnvironmentPolicy("start_app", missing_locale, status, sizeof(status)) ==
                  -1 &&
              strstr(status, "missing-locale") != NULL,
          "reject: missing locale named");

    const char* relative =
        "{\"filesDir\":\"rel/files\",\"cacheDir\":\"/c\",\"tempDir\":\"/t\",\"locale\":\"en-US\"}";
    Check(OhosHostApplyEnvironmentPolicy("start_app", relative, status, sizeof(status)) == -1 &&
              strstr(status, "relative-filesDir") != NULL,
          "reject: relative filesDir rejected");

    Check(OhosHostApplyEnvironmentPolicy("start_app", NULL, status, sizeof(status)) == -1 &&
              strstr(status, "missing-context") != NULL,
          "reject: NULL context rejected");

    UnsetEnv("OHOS_HOST_APP_CONTEXT");
    Check(OhosHostApplyEnvironmentPolicyFromEnv("run_app", status, sizeof(status)) == -1 &&
              strstr(status, "missing-context") != NULL,
          "env: missing OHOS_HOST_APP_CONTEXT rejected");
    setenv("OHOS_HOST_APP_CONTEXT", full, 1);
    Check(OhosHostApplyEnvironmentPolicyFromEnv("run_app", status, sizeof(status)) == 0 &&
              Eq(getenv("HOME"), "/data/storage/el2/base/files") &&
              Eq(getenv("TMPDIR"), "/data/storage/el2/base/tmp") &&
              Eq(getenv("LANG"), "zh-Hans-CN"),
          "env: OHOS_HOST_APP_CONTEXT applies the sandbox environment");
    UnsetEnv("OHOS_HOST_APP_CONTEXT");

    printf("host-environment: %d checks, %d failure(s)\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
