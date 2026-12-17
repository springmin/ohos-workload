// ICU library preloading and ICU_DATA policy for the native host.
#ifndef OPENHARMONY_HOST_ICU_H
#define OPENHARMONY_HOST_ICU_H

#include <stddef.h>

// Preloads the device ICU libraries and exports ICU_DATA before hostfxr/coreclr or a NativeAOT
// application starts. Missing libraries or data are reported in status_line without setting
// DOTNET_SYSTEM_GLOBALIZATION_INVARIANT; invariant mode is only used when explicitly requested
// (DOTNET_SYSTEM_GLOBALIZATION_INVARIANT or DOTNET_OHOS_ICU=0). Returns 0 when ICU is available
// or invariant was requested, 1 when ICU libraries are unavailable (launch continues).
int OhosHostPrepareIcu(const char* caller, const char* app_dir, const char* context_json,
                       char* status_line, size_t status_size);

#endif
