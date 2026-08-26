#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <dirent.h>
#include <stdarg.h>
#include "upac.h"

#define REPO_CACHE_DIR UPAC_CACHE_DIR "/repo"

static int run_cmd(const char *fmt, ...) {
    char cmd[2048];
    va_list args;
    va_start(args, fmt);
    vsnprintf(cmd, sizeof(cmd), fmt, args);
    va_end(args);

    printf("[upac] Running: %s\n", cmd);
    int ret = system(cmd);
    if (WIFEXITED(ret) && WEXITSTATUS(ret) == 0) return 0;
    return -1;
}

int mkdir_p(const char *path) {
    char tmp[1024];
    char *p = NULL;
    size_t len;

    snprintf(tmp, sizeof(tmp), "%s", path);
    len = strlen(tmp);
    if (tmp[len - 1] == '/') tmp[len - 1] = 0;

    for (p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    return mkdir(tmp, 0755);
}

int upac_update_db(void) {
    mkdir_p(UPAC_CACHE_DIR);
    mkdir_p(REPO_CACHE_DIR);

    if (run_cmd("git clone --depth 1 %s %s 2>/dev/null || git -C %s pull",
                UPAC_REPO_URL, REPO_CACHE_DIR, REPO_CACHE_DIR) != 0) {
        fprintf(stderr, "[upac] Failed to update repository\n");
        return -1;
    }

    printf("[upac] Repository updated\n");
    return 0;
}

static char *find_build_file(const char *repo_dir, const char *pkg_path) {
    static char path[1024];
    snprintf(path, sizeof(path), "%s/%s.build", repo_dir, pkg_path);
    if (access(path, R_OK) == 0) return path;

    snprintf(path, sizeof(path), "%s/%s", repo_dir, pkg_path);
    if (access(path, R_OK) == 0) return path;

    return NULL;
}

Package *upac_load_repo_package(const char *pkg_path) {
    if (access(REPO_CACHE_DIR, R_OK) != 0) {
        printf("[upac] Repository not cached, updating...\n");
        if (upac_update_db() != 0) return NULL;
    }

    char *build_file = find_build_file(REPO_CACHE_DIR, pkg_path);
    if (!build_file) {
        fprintf(stderr, "[upac] Package '%s' not found in repository\n", pkg_path);
        return NULL;
    }

    return upac_parse_build_file(build_file);
}

int upac_search_repo(const char *query) {
    if (access(REPO_CACHE_DIR, R_OK) != 0) {
        if (upac_update_db() != 0) return -1;
    }

    printf("[upac] Searching repository for '%s':\n", query);

    char cmd[1024];
    snprintf(cmd, sizeof(cmd),
             "find %s -name '*.build' | xargs grep -l '%s' 2>/dev/null | sed 's|%s/||;s|\\.build$||'",
             REPO_CACHE_DIR, query, REPO_CACHE_DIR);

    return run_cmd("%s", cmd);
}
