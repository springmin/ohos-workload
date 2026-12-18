// OpenHarmony ICU preloading and ICU_DATA policy for the native host.
//
// The device ICU libraries (libhmicuuc.z.so / libhmicui18n.z.so) carry versioned symbols
// (u_strlen_72, u_strlen_74, ...). System.Globalization.Native attaches to these libraries with
// RTLD_NOLOAD when the host has preloaded them; ICU data extracted by the ArkTS shell under
// <filesDir>/icu is exported through ICU_DATA before the runtime starts. A missing library or
// data file is diagnosed but never silently replaced with invariant globalization.
// dladdr() (GNU source) locates this library's own directory for the ICU preload candidates; the
// define must precede the first libc header (clang++ on OpenHarmony already predefines it).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include "host_icu.h"

#include <dlfcn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "host_environment.h"

static void SetStatus(char* status_line, size_t status_size, const char* format, ...) {
    if (status_line == NULL || status_size == 0) {
        return;
    }
    va_list args;
    va_start(args, format);
    vsnprintf(status_line, status_size, format, args);
    va_end(args);
}

static int EnvIsTruthy(const char* name) {
    const char* value = getenv(name);
    if (value == NULL || value[0] == '\0') {
        return 0;
    }
    return strcmp(value, "1") == 0 || strcmp(value, "true") == 0 ||
           strcmp(value, "TRUE") == 0 || strcmp(value, "yes") == 0;
}

static void* OpenIcuLibrary(const char* own_dir, const char* app_dir, const char* name,
                            char* used_path, size_t used_path_size) {
    if (used_path != NULL && used_path_size > 0) {
        used_path[0] = '\0';
    }

    // Prefer the signed HAP libraries next to the staged payload so the ICU version and data
    // file match the app's API band; the loader's search path is the direct-run fallback.
    char own_candidate[4096];
    char app_candidate[4096];
    const char* candidates[2];
    int count = 0;
    if (app_dir != NULL && app_dir[0] == '/') {
        int written = snprintf(app_candidate, sizeof(app_candidate), "%s/%s", app_dir, name);
        if (written > 0 && (size_t)written < sizeof(app_candidate)) {
            candidates[count++] = app_candidate;
        }
    }
    if (own_dir != NULL && own_dir[0] != '\0') {
        int written = snprintf(own_candidate, sizeof(own_candidate), "%s/%s", own_dir, name);
        if (written > 0 && (size_t)written < sizeof(own_candidate)) {
            candidates[count++] = own_candidate;
        }
    }
    for (int i = 0; i < count; i++) {
        if (access(candidates[i], R_OK) != 0) {
            continue;
        }
        void* handle = dlopen(candidates[i], RTLD_LAZY | RTLD_GLOBAL);
        if (handle != NULL) {
            if (used_path != NULL && used_path_size > 0) {
                snprintf(used_path, used_path_size, "%s", candidates[i]);
            }
            return handle;
        }
    }

#if !defined(OHOS_HOST_ICU_TESTING)
    void* handle = dlopen(name, RTLD_LAZY | RTLD_GLOBAL);
    if (handle != NULL) {
        if (used_path != NULL && used_path_size > 0) {
            snprintf(used_path, used_path_size, "%s", name);
        }
        return handle;
    }
#endif

    if (used_path != NULL && used_path_size > 0 && count > 0) {
        snprintf(used_path, used_path_size, "%s", candidates[count - 1]);
    }
    return NULL;
}

static int OwnDirectory(char* dir, size_t dir_size) {
    Dl_info info;
    if (dir == NULL || dir_size == 0 ||
        dladdr((void*)&OhosHostPrepareIcu, &info) == 0 || info.dli_fname == NULL) {
        return -1;
    }
    const char* slash = strrchr(info.dli_fname, '/');
    if (slash == NULL) {
        return -1;
    }
    size_t len = (size_t)(slash - info.dli_fname);
    if (len == 0 || len >= dir_size) {
        return -1;
    }
    memcpy(dir, info.dli_fname, len);
    dir[len] = '\0';
    return 0;
}

int OhosHostPrepareIcu(const char* caller, const char* app_dir, const char* context_json,
                       char* status_line, size_t status_size) {
    static void* icuuc = NULL;
    static void* icui18n = NULL;

    char data_dir[2200];
    const char* data_source = "system";
    const char* icu_data_out = getenv("ICU_DATA");
    if (OhosHostResolveIcuDataDir(context_json, data_dir, sizeof(data_dir))) {
        setenv("ICU_DATA", data_dir, 1);
        icu_data_out = getenv("ICU_DATA");
        data_source = "app";
    } else if (icu_data_out != NULL && icu_data_out[0] != '\0') {
        data_source = "env";
    } else {
        icu_data_out = "<unset>";
    }

    const char* name = caller != NULL ? caller : "(null)";
    if (EnvIsTruthy("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT") ||
        (getenv("DOTNET_OHOS_ICU") != NULL && strcmp(getenv("DOTNET_OHOS_ICU"), "0") == 0)) {
        if (!EnvIsTruthy("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT")) {
            setenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT", "1", 1);
        }
        SetStatus(status_line, status_size,
                  "OHOS_DOTNET globalization: invariant=1 icu=0 data=%s icu_data=%s source=env",
                  data_source, icu_data_out != NULL ? icu_data_out : "<unset>");
        return 0;
    }

    char messages[512];
    messages[0] = '\0';
    if (icuuc == NULL || icui18n == NULL) {
        char own_dir[4096];
        own_dir[0] = '\0';
        (void)OwnDirectory(own_dir, sizeof(own_dir));
        char used_uc[4096];
        char used_i18n[4096];
        icuuc = OpenIcuLibrary(own_dir, app_dir, "libhmicuuc.z.so", used_uc, sizeof(used_uc));
        if (icuuc != NULL) {
            icui18n = OpenIcuLibrary(own_dir, app_dir, "libhmicui18n.z.so", used_i18n,
                                     sizeof(used_i18n));
        }
        if (icuuc == NULL || icui18n == NULL) {
            snprintf(messages, sizeof(messages),
                     "OHOS_DOTNET globalization: icu libs missing (%s; %s); source=preload",
                     icuuc != NULL ? "libhmicuuc.z.so loaded" : "libhmicuuc.z.so missing",
                     icui18n != NULL ? "libhmicui18n.z.so loaded" : "libhmicui18n.z.so missing");
            if (icuuc != NULL) {
                dlclose(icuuc);
                icuuc = NULL;
            }
            if (icui18n != NULL) {
                dlclose(icui18n);
                icui18n = NULL;
            }
            SetStatus(status_line, status_size,
                      "OHOS_DOTNET globalization: invariant=0 icu=0 data=%s icu_data=%s "
                      "caller=%s %s",
                      data_source, icu_data_out, name, messages);
            return 1;
        }
    }

    SetStatus(status_line, status_size,
              "OHOS_DOTNET globalization: invariant=0 icu=1 data=%s icu_data=%s caller=%s "
              "source=preload",
              data_source, icu_data_out, name);
    return 0;
}
