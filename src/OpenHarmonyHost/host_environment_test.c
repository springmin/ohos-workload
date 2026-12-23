// Off-device unit tests for the host environment helper (P0-1).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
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

    // Capture the caller's scratch TMPDIR before the environment-policy cases below overwrite
    // it with the sandbox temp path; the tzdata fixture must live under the harness temp dir.
    char tz_base_buf[500];
    const char* tz_base = getenv("TMPDIR");
    if (tz_base != NULL && tz_base[0] != '\0') {
        snprintf(tz_base_buf, sizeof(tz_base_buf), "%s", tz_base);
        tz_base = tz_base_buf;
    } else {
        tz_base = "/tmp";
    }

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

    // Time-zone directory contract: <filesDir>/tzdata is exported as TZDIR only when a
    // readable TZif zone is present; otherwise the resolver leaves the environment alone.
    char tz_root[512];
    char tz_dir[600];
    char tz_utc[700];
    char tz_etc_dir[700];
    char tz_etc_utc[800];
    char tz_context[1024];
    snprintf(tz_root, sizeof(tz_root), "%s/host-env-tz-%lu", tz_base,
             (unsigned long)getpid());
    snprintf(tz_dir, sizeof(tz_dir), "%s/tzdata", tz_root);
    snprintf(tz_utc, sizeof(tz_utc), "%s/UTC", tz_dir);
    snprintf(tz_etc_dir, sizeof(tz_etc_dir), "%s/Etc", tz_dir);
    snprintf(tz_etc_utc, sizeof(tz_etc_utc), "%s/UTC", tz_etc_dir);
    snprintf(tz_context, sizeof(tz_context),
             "{\"filesDir\":\"%s\",\"cacheDir\":\"/c\",\"tempDir\":\"/t\",\"locale\":\"en-US\"}",
             tz_root);

    Check(mkdir(tz_root, 0700) == 0 && mkdir(tz_dir, 0700) == 0,
          "tzdata: temporary filesDir and tzdata directories created");
    Check(!OhosHostResolveTzDataDir(tz_context, out, sizeof(out)) && out[0] == '\0',
          "tzdata: empty tzdata directory is not exported");
    Check(!OhosHostResolveTzDataDir(NULL, out, sizeof(out)) &&
              !OhosHostResolveTzDataDir("{\"filesDir\":\"relative\"}", out, sizeof(out)),
          "tzdata: NULL or relative filesDir rejected");
    Check(!OhosHostResolveTzDataDir(tz_context, out, 2) && out[0] == '\0',
          "tzdata: too-small output buffer rejected");

    FILE* tz_file = fopen(tz_utc, "wb");
    if (tz_file != NULL) {
        fwrite("TZif", 1, 4, tz_file);
        fclose(tz_file);
    }
    Check(OhosHostResolveTzDataDir(tz_context, out, sizeof(out)) == 1 && Eq(out, tz_dir),
          "tzdata: UTC probes <filesDir>/tzdata");
    UnsetEnv("TZDIR");
    Check(OhosHostApplyEnvironmentPolicy("start_app", tz_context, status, sizeof(status)) == 0 &&
              Eq(getenv("TZDIR"), tz_dir) && strstr(status, "TZDIR=") != NULL &&
              strstr(status, tz_dir) != NULL,
          "tzdata: environment policy exports TZDIR=<filesDir>/tzdata");
    Check(OhosHostApplyEnvironmentPolicy("start_app", tz_context, status, sizeof(status)) == 0 &&
              Eq(getenv("TZDIR"), tz_dir),
          "tzdata: TZDIR has no trailing slash");
    Check(unlink(tz_utc) == 0 && mkdir(tz_etc_dir, 0700) == 0,
          "tzdata: UTC probe removed and Etc directory created");
    tz_file = fopen(tz_etc_utc, "wb");
    if (tz_file != NULL) {
        fwrite("TZif", 1, 4, tz_file);
        fclose(tz_file);
    }
    Check(OhosHostResolveTzDataDir(tz_context, out, sizeof(out)) == 1 && Eq(out, tz_dir),
          "tzdata: Etc/UTC alternative probes <filesDir>/tzdata");
    unlink(tz_etc_utc);
    rmdir(tz_etc_dir);
    rmdir(tz_dir);
    rmdir(tz_root);

    printf("host-environment: %d checks, %d failure(s)\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
