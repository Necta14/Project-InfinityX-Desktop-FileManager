// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Project InfinityX Desktop contributors
/*
 * infinityx-filemanager-launch: a fast path for "infinityx-filemanager <folder>".
 *
 * A window is opened by the File Manager already running in the session; asking it takes
 * one D-Bus call. Doing that from the real binary means loading Qt, KIO and the
 * rest first, only to exit. This program links nothing but libsystemd, makes the
 * call and exits; when no File Manager answers (or the arguments are not a plain "open
 * this"), it becomes the real binary, which sits next to it.
 */
#define _GNU_SOURCE
#include <limits.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

static void run_real(char **argv)
{
    char self[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
    if (n > 0) {
        self[n] = '\0';
        char *slash = strrchr(self, '/');
        if (slash && (size_t)(slash - self) + sizeof "/infinityx-filemanager" < sizeof self) {
            strcpy(slash, "/infinityx-filemanager");
            execv(self, argv);
        }
    }
    perror("infinityx-filemanager");
    exit(127);
}

/* "docs/a b.txt" -> "file:///cwd/docs/a%20b.txt"; anything with a scheme goes as it is. */
static char *to_uri(const char *arg)
{
    const char *colon = strchr(arg, ':');
    if (colon && colon > arg && arg[0] != '/') {
        bool scheme = true;
        for (const char *p = arg; p < colon; ++p) {
            if (!((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (p > arg && ((*p >= '0' && *p <= '9') || strchr("+.-", *p))))) {
                scheme = false;
            }
        }
        if (scheme && colon - arg > 1) {
            return strdup(arg);
        }
    }
    char path[PATH_MAX * 2];
    if (arg[0] == '/') {
        snprintf(path, sizeof path, "%s", arg);
    } else {
        char cwd[PATH_MAX];
        if (!getcwd(cwd, sizeof cwd)) {
            return NULL;
        }
        snprintf(path, sizeof path, "%s/%s", cwd, strcmp(arg, ".") == 0 ? "" : arg);
    }
    char *out = malloc(strlen(path) * 3 + 8);
    if (!out) {
        return NULL;
    }
    char *w = out + sprintf(out, "file://");
    for (const unsigned char *p = (const unsigned char *)path; *p; ++p) {
        if ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9') || strchr("/-._~", *p)) {
            *w++ = (char)*p;
        } else {
            w += sprintf(w, "%%%02X", *p);
        }
    }
    *w = '\0';
    return out;
}

int main(int argc, char **argv)
{
    bool select = false, properties = false;
    char **uris = calloc((size_t)argc + 1, sizeof *uris);
    int count = 0;
    if (!uris || getenv("IXFM_PICKER_TEST")) {
        run_real(argv);
    }
    for (int i = 1; i < argc; ++i) {
        const char *arg = argv[i];
        if (strcmp(arg, "--select") == 0) {
            select = true;
        } else if (strcmp(arg, "--properties") == 0) {
            properties = true;
        } else if (strcmp(arg, "--new-window") == 0) {
            /* every request opens a window */
        } else if (arg[0] == '-') {
            run_real(argv); /* --daemon, --portal, --standalone, test hooks: not ours */
        } else if (!(uris[count++] = to_uri(arg))) {
            run_real(argv);
        }
    }

    sd_bus *bus = NULL;
    sd_bus_message *call = NULL;
    const char *token = getenv("XDG_ACTIVATION_TOKEN");
    const char *method = properties ? "ShowItemProperties" : select ? "ShowItems" : "ShowFolders";
    bool ok = sd_bus_open_user(&bus) >= 0
        && sd_bus_message_new_method_call(bus, &call, "org.infinityx.filemanager", "/org/freedesktop/FileManager1",
                                          "org.freedesktop.FileManager1", method) >= 0
        /* no activation: when nobody runs, the real binary becomes the session's File Manager */
        && sd_bus_message_set_auto_start(call, 0) >= 0
        && sd_bus_message_append_strv(call, uris) >= 0
        && sd_bus_message_append(call, "s", token ? token : "") >= 0
        && sd_bus_call(bus, call, 5 * 1000 * 1000, NULL, NULL) >= 0;
    if (!ok) {
        run_real(argv);
    }
    return 0;
}
