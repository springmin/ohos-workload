#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

int main(int argc, char** argv) {
    if (argc < 5) { fprintf(stderr, "usage: %s direct|preload <glib> <libdir> <name>\n", argv[0]); return 2; }
    const char* mode = argv[1];
    const char* glib_path = argv[2];
    const char* libdir = argv[3];
    const char* pc_name = argv[4];
    char p1[4096], p2[4096];
    snprintf(p1, sizeof(p1), "%s/libhmicuuc.z.so", libdir);
    snprintf(p2, sizeof(p2), "%s/libhmicui18n.z.so", libdir);
    if (strcmp(mode, "preload") == 0) {
        void* a = dlopen(p1, RTLD_LAZY | RTLD_GLOBAL);
        void* b = dlopen(p2, RTLD_LAZY | RTLD_GLOBAL);
        printf("preload uc=%p i18n=%p\n", a, b);
        if (!a || !b) return 3;
    }
    void* h = dlopen(glib_path, RTLD_NOW | RTLD_LOCAL);
    if (!h) { fprintf(stderr, "dlopen glib failed: %s\n", dlerror()); return 4; }
    int32_t (*load)(void) = (int32_t(*)(void))dlsym(h, "GlobalizationNative_LoadICU");
    int32_t (*ver)(void) = (int32_t(*)(void))dlsym(h, "GlobalizationNative_GetICUVersion");
    if (!load || !ver) { fprintf(stderr, "dlsym failed: %s\n", dlerror()); return 5; }
    int32_t rc = load();
    int32_t v = ver();
    int major = (v >> 24) & 0xff;
    void* uc = dlopen("libhmicuuc.z.so", RTLD_NOW | RTLD_NOLOAD);
    if (!uc) uc = dlopen(p1, RTLD_NOW | RTLD_LOCAL);
    void* i18n = dlopen("libhmicui18n.z.so", RTLD_NOW | RTLD_NOLOAD);
    if (!i18n) i18n = dlopen(p2, RTLD_NOW | RTLD_LOCAL);
    char sym[64];
    int32_t sl = -1;
    if (uc) {
        snprintf(sym, sizeof(sym), "u_strlen_%d", major);
        int32_t (*u_strlen)(const uint16_t*) = (int32_t(*)(const uint16_t*))dlsym(uc, sym);
        if (u_strlen) { uint16_t s[] = {'a', 'b', 0}; sl = u_strlen(s); }
    }
    int clone_ok = 0;
    if (i18n) {
        char sopen[64], sclone[64], sclose[64];
        snprintf(sopen, sizeof(sopen), "ucol_open_%d", major);
        snprintf(sclone, sizeof(sclone), "ucol_clone_%d", major);
        snprintf(sclose, sizeof(sclose), "ucol_close_%d", major);
        void* (*uopen)(const char*, int32_t*) = (void*(*)(const char*, int32_t*))dlsym(i18n, sopen);
        void* (*uclone)(const void*, int32_t*) = (void*(*)(const void*, int32_t*))dlsym(i18n, sclone);
        void (*uclose)(void*) = (void(*)(void*))dlsym(i18n, sclose);
        if (uopen && uclone && uclose) {
            int32_t status = 0;
            void* coll = uopen("en", &status);
            if (coll && status <= 0) {
                status = 0;
                void* copy = uclone(coll, &status);
                if (copy && status <= 0) { clone_ok = 1; uclose(copy); }
                uclose(coll);
            }
        }
    }
    printf("RESULT mode=%s LoadICU=%d ICUVersion=%d.%d.%d.%d pcref=%s u_strlen=%d ucol_clone=%d\n",
           mode, rc, major, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff, pc_name, sl, clone_ok);
    return (rc == 1 && sl == 2 && clone_ok) ? 0 : 6;
}
