// OpenHarmony runtime environment contract for the native host.
//
// The HAP sandbox gives the shell the app's writable directories and the system locale. Set
// them in the process environment before hostfxr/coreclr or a NativeAOT shared library starts:
// CoreLib/host contracts (Path.GetTempPath, Environment.GetFolderPath, culture, TZDIR) must
// observe the sandbox directories and locale instead of /tmp, /system/bin or an empty culture.
#define _POSIX_C_SOURCE 200809L

#include "host_environment.h"

#include <dirent.h>
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void SetStatus(char* status_line, size_t status_size, const char* format, ...) {
    if (status_line == NULL || status_size == 0) {
        return;
    }
    va_list args;
    va_start(args, format);
    vsnprintf(status_line, status_size, format, args);
    va_end(args);
}

int OhosHostJsonString(const char* json, const char* key, char* out, size_t out_size) {
    if (out != NULL && out_size > 0) {
        out[0] = '\0';
    }
    if (json == NULL || key == NULL || out == NULL || out_size < 2) {
        return 0;
    }
    char needle[64];
    int written = snprintf(needle, sizeof(needle), "\"%s\"", key);
    if (written <= 0 || (size_t)written >= sizeof(needle)) {
        return 0;
    }
    const char* cursor = strstr(json, needle);
    if (cursor == NULL) {
        return 0;
    }
    cursor = strchr(cursor + written, ':');
    if (cursor == NULL) {
        return 0;
    }
    cursor++;
    while (*cursor == ' ' || *cursor == '\t' || *cursor == '\n' || *cursor == '\r') {
        cursor++;
    }
    if (*cursor != '"') {
        return 0;
    }
    cursor++;
    size_t used = 0;
    while (*cursor != '\0' && *cursor != '"') {
        if (*cursor == '\\' && cursor[1] != '\0') {
            cursor++;
        }
        if (used + 1 >= out_size) {
            out[0] = '\0';
            return 0;
        }
        out[used++] = *cursor++;
    }
    out[used] = '\0';
    return *cursor == '"' && used > 0;
}

static int SetEnvValue(const char* name, const char* value, char* status_line, size_t status_size) {
    if (setenv(name, value, 1) != 0) {
        SetStatus(status_line, status_size, "environment: error=setenv-%s-errno-%d", name, errno);
        return -1;
    }
    return 0;
}

static int ReadRequiredPath(const char* context_json, const char* key, char* out, size_t out_size,
                            char* status_line, size_t status_size) {
    if (!OhosHostJsonString(context_json, key, out, out_size)) {
        SetStatus(status_line, status_size, "environment: error=missing-%s", key);
        return -1;
    }
    if (out[0] != '/') {
        SetStatus(status_line, status_size, "environment: error=relative-%s", key);
        return -1;
    }
    return 0;
}

int OhosHostApplyEnvironmentPolicy(const char* caller, const char* context_json,
                                   char* status_line, size_t status_size) {
    if (status_line != NULL && status_size > 0) {
        status_line[0] = '\0';
    }
    if (context_json == NULL || context_json[0] == '\0') {
        SetStatus(status_line, status_size, "environment: error=missing-context");
        return -1;
    }

    char files_dir[2048];
    char cache_dir[2048];
    char temp_dir[2048];
    char locale[256];
    if (ReadRequiredPath(context_json, "filesDir", files_dir, sizeof(files_dir), status_line,
                         status_size) != 0 ||
        ReadRequiredPath(context_json, "cacheDir", cache_dir, sizeof(cache_dir), status_line,
                         status_size) != 0 ||
        ReadRequiredPath(context_json, "tempDir", temp_dir, sizeof(temp_dir), status_line,
                         status_size) != 0) {
        return -1;
    }
    if (!OhosHostJsonString(context_json, "locale", locale, sizeof(locale))) {
        SetStatus(status_line, status_size, "environment: error=missing-locale");
        return -1;
    }

    char xdg_data_home[2200];
    char xdg_config_home[2100];
    int data_len = snprintf(xdg_data_home, sizeof(xdg_data_home), "%s/.local/share", files_dir);
    int config_len = snprintf(xdg_config_home, sizeof(xdg_config_home), "%s/.config", files_dir);
    if (data_len <= 0 || (size_t)data_len >= sizeof(xdg_data_home) ||
        config_len <= 0 || (size_t)config_len >= sizeof(xdg_config_home)) {
        SetStatus(status_line, status_size, "environment: error=path-too-long");
        return -1;
    }

    if (SetEnvValue("HOME", files_dir, status_line, status_size) != 0 ||
        SetEnvValue("TMPDIR", temp_dir, status_line, status_size) != 0 ||
        SetEnvValue("XDG_DATA_HOME", xdg_data_home, status_line, status_size) != 0 ||
        SetEnvValue("XDG_CONFIG_HOME", xdg_config_home, status_line, status_size) != 0 ||
        SetEnvValue("XDG_CACHE_HOME", cache_dir, status_line, status_size) != 0 ||
        SetEnvValue("LANG", locale, status_line, status_size) != 0) {
        return -1;
    }

    char tzdata_dir[2200];
    int have_tzdata = OhosHostResolveTzDataDir(context_json, tzdata_dir, sizeof(tzdata_dir));
    if (have_tzdata && SetEnvValue("TZDIR", tzdata_dir, status_line, status_size) != 0) {
        return -1;
    }

    SetStatus(status_line, status_size,
              "environment: applied caller=%s HOME=%s TMPDIR=%s XDG_DATA_HOME=%s "
              "XDG_CONFIG_HOME=%s XDG_CACHE_HOME=%s LANG=%s TZDIR=%s",
              caller != NULL ? caller : "(null)", files_dir, temp_dir, xdg_data_home,
              xdg_config_home, cache_dir, locale, have_tzdata ? tzdata_dir : "(unset)");
    return 0;
}

int OhosHostApplyEnvironmentPolicyFromEnv(const char* caller, char* status_line,
                                          size_t status_size) {
    const char* context = getenv("OHOS_HOST_APP_CONTEXT");
    if (context == NULL || context[0] == '\0') {
        SetStatus(status_line, status_size, "environment: error=missing-context");
        return -1;
    }
    return OhosHostApplyEnvironmentPolicy(caller, context, status_line, status_size);
}

static int HasTzDataFile(const char* dir) {
    static const char* const probes[] = { "UTC", "Etc/UTC" };
    char path[2300];
    for (size_t i = 0; i < sizeof(probes) / sizeof(probes[0]); i++) {
        int written = snprintf(path, sizeof(path), "%s/%s", dir, probes[i]);
        if (written <= 0 || (size_t)written >= sizeof(path)) {
            continue;
        }
        struct stat info;
        if (stat(path, &info) == 0 && S_ISREG(info.st_mode) && access(path, R_OK) == 0) {
            return 1;
        }
    }
    return 0;
}

int OhosHostResolveTzDataDir(const char* context_json, char* out, size_t out_size) {
    if (out != NULL && out_size > 0) {
        out[0] = '\0';
    }
    if (context_json == NULL || out == NULL || out_size < 2) {
        return 0;
    }
    char files_dir[2048];
    if (!OhosHostJsonString(context_json, "filesDir", files_dir, sizeof(files_dir)) ||
        files_dir[0] != '/') {
        return 0;
    }
    char path[2200];
    int written = snprintf(path, sizeof(path), "%s/tzdata", files_dir);
    if (written <= 0 || (size_t)written >= sizeof(path) ||
        !HasTzDataFile(path)) {
        return 0;
    }
    written = snprintf(out, out_size, "%s", path);
    if (written <= 0 || (size_t)written >= out_size) {
        out[0] = '\0';
        return 0;
    }
    return 1;
}

static int HasIcuDataFile(const char* dir) {
    DIR* handle = opendir(dir);
    if (handle == NULL) {
        return 0;
    }
    int found = 0;
    struct dirent* entry;
    while ((entry = readdir(handle)) != NULL) {
        const char* name = entry->d_name;
        size_t len = strlen(name);
        if (len > 8 && strncmp(name, "icudt", 5) == 0 &&
            strcmp(name + len - 4, ".dat") == 0) {
            found = 1;
            break;
        }
    }
    closedir(handle);
    return found;
}

int OhosHostResolveIcuDataDir(const char* context_json, char* out, size_t out_size) {
    if (out != NULL && out_size > 0) {
        out[0] = '\0';
    }
    if (context_json == NULL || out == NULL || out_size < 2) {
        return 0;
    }
    char files_dir[2048];
    if (!OhosHostJsonString(context_json, "filesDir", files_dir, sizeof(files_dir)) ||
        files_dir[0] != '/') {
        return 0;
    }
    char path[2200];
    int written = snprintf(path, sizeof(path), "%s/icu", files_dir);
    if (written <= 0 || (size_t)written >= sizeof(path)) {
        return 0;
    }
    if (!HasIcuDataFile(path)) {
        return 0;
    }
    written = snprintf(out, out_size, "%s/", path);
    if (written <= 0 || (size_t)written >= out_size) {
        out[0] = '\0';
        return 0;
    }
    return 1;
}
