// Off-device unit tests for the host ICU preload/data policy (P0-3).
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "host_environment.h"
#include "host_icu.h"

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

static int Eq(const char* actual, const char* expected) {
    return actual != NULL && expected != NULL && strcmp(actual, expected) == 0;
}

int main(int argc, char** argv) {
    if (argc < 4) {
        fprintf(stderr, "usage: %s <work-dir> <missing-lib-dir> <fake-lib-dir>\n", argv[0]);
        return 2;
    }
    const char* work = argv[1];
    const char* missing_lib_dir = argv[2];
    const char* fake_lib_dir = argv[3];
    char status[2048];
    char files_dir[1024];
    snprintf(files_dir, sizeof(files_dir), "%s/files", work);
    mkdir(files_dir, 0700);
    char icu_dir[1200];
    snprintf(icu_dir, sizeof(icu_dir), "%s/icu", files_dir);
    mkdir(icu_dir, 0700);
    char data_path[1300];
    snprintf(data_path, sizeof(data_path), "%s/icudt72l.dat", icu_dir);
    FILE* data = fopen(data_path, "wb");
    if (data != NULL) {
        fputs("icu-data", data);
        fclose(data);
    }
    char context[2048];
    snprintf(context, sizeof(context),
             "{\"appDir\":\"/app\",\"filesDir\":\"%s\",\"cacheDir\":\"/cache\","
             "\"tempDir\":\"/tmp\",\"locale\":\"en-US\"}",
             files_dir);

    char data_out[1200];
    char expected_icu_data[1300];
    snprintf(expected_icu_data, sizeof(expected_icu_data), "%s/icu/", files_dir);
    Check(OhosHostResolveIcuDataDir(context, data_out, sizeof(data_out)) == 1 &&
              strstr(data_out, "/icu/") != NULL,
          "data: extracted filesDir/icu/icudt*.dat resolves");
    const char* no_data =
        "{\"appDir\":\"/app\",\"filesDir\":\"/does/not/exist\",\"cacheDir\":\"/cache\","
        "\"tempDir\":\"/tmp\",\"locale\":\"en-US\"}";
    Check(OhosHostResolveIcuDataDir(no_data, data_out, sizeof(data_out)) == 0 &&
              data_out[0] == '\0',
          "data: missing ICU directory returns not found");

    unsetenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT");
    unsetenv("DOTNET_OHOS_ICU");
    unsetenv("ICU_DATA");

    int rc = OhosHostPrepareIcu("test", missing_lib_dir, context, status, sizeof(status));
    Check(rc == 1 && strstr(status, "icu=0") != NULL && strstr(status, "data=app") != NULL,
          "preload: missing ICU libraries are diagnosed without invariant fallback");
    Check(getenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT") == NULL,
          "preload: missing ICU libraries leave invariant mode unset");
    Check(Eq(getenv("ICU_DATA"), expected_icu_data), "preload: ICU_DATA points at the extracted directory");

    setenv("DOTNET_OHOS_ICU", "0", 1);
    rc = OhosHostPrepareIcu("test", missing_lib_dir, context, status, sizeof(status));
    Check(rc == 0 && strstr(status, "invariant=1") != NULL &&
              Eq(getenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT"), "1"),
          "invariant: DOTNET_OHOS_ICU=0 is an explicit opt-out");
    unsetenv("DOTNET_OHOS_ICU");
    unsetenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT");

    rc = OhosHostPrepareIcu("test", fake_lib_dir, context, status, sizeof(status));
    Check(rc == 0 && strstr(status, "icu=1") != NULL && strstr(status, "source=preload") != NULL,
          "preload: both libhmicuuc.z.so and libhmicui18n.z.so load from app_dir");
    char uc_path[1300];
    char i18n_path[1300];
    snprintf(uc_path, sizeof(uc_path), "%s/libhmicuuc.z.so", fake_lib_dir);
    snprintf(i18n_path, sizeof(i18n_path), "%s/libhmicui18n.z.so", fake_lib_dir);
    Check(dlopen(uc_path, RTLD_LAZY | RTLD_NOLOAD) != NULL &&
              dlopen(i18n_path, RTLD_LAZY | RTLD_NOLOAD) != NULL,
          "preload: libraries stay loaded for RTLD_NOLOAD attachment");

    unsetenv("ICU_DATA");
    rc = OhosHostPrepareIcu("test", fake_lib_dir, no_data, status, sizeof(status));
    Check(rc == 0 && strstr(status, "data=system") != NULL &&
              strstr(status, "icu_data=<unset>") != NULL,
          "data: missing extracted data leaves ICU_DATA to the platform default");

    printf("host-icu: %d checks, %d failure(s)\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
