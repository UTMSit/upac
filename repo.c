#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <dirent.h>
#include <stdarg.h>
#include <ctype.h>
#include "upac.h"

static int run_cmd(const char *fmt, ...) {
    char cmd[2048];
    va_list args;
    va_start(args, fmt);
    vsnprintf(cmd, sizeof(cmd), fmt, args);
    va_end(args);

    printf("[upac] Running: %s\n", cmd);
    fflush(stdout);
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
    if (len > 0 && tmp[len - 1] == '/') tmp[len - 1] = 0;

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
    mkdir_p(UPAC_REPO_CACHE_DIR);

    struct stat st;
    if (stat(UPAC_REPO_CACHE_DIR, &st) == 0) {
        char git_check[2048];
        snprintf(git_check, sizeof(git_check), "git -C '%s' rev-parse --git-dir >/dev/null 2>&1", UPAC_REPO_CACHE_DIR);
        if (system(git_check) != 0) {
            printf("[upac] Corrupted repo cache, removing and recloning...\n");
            fflush(stdout);
            char rm_cmd[2048];
            snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", UPAC_REPO_CACHE_DIR);
            int rm_ret = system(rm_cmd);
            (void)rm_ret;
            mkdir_p(UPAC_REPO_CACHE_DIR);
        }
    }

    if (run_cmd("git clone --depth 1 '%s' '%s' 2>/dev/null || git -C '%s' pull",
                UPAC_REPO_URL, UPAC_REPO_CACHE_DIR, UPAC_REPO_CACHE_DIR) != 0) {
        fprintf(stderr, "[upac] Failed to update repository\n");
        fflush(stderr);
        return -1;
    }

    printf("[upac] Repository updated\n");
    fflush(stdout);
    return 0;
}

static char *find_build_file(const char *repo_dir, const char *pkg_path) {
    static char path[1024];
    snprintf(path, sizeof(path), "%s/%s.build", repo_dir, pkg_path);
    if (access(path, R_OK) == 0) {
        struct stat st;
        if (stat(path, &st) == 0 && S_ISREG(st.st_mode)) return path;
    }

    snprintf(path, sizeof(path), "%s/%s", repo_dir, pkg_path);
    if (access(path, R_OK) == 0) {
        struct stat st;
        if (stat(path, &st) == 0 && S_ISREG(st.st_mode)) return path;
    }

    return NULL;
}

Package *upac_load_repo_package(const char *pkg_path) {
    char git_dir[1024];
    snprintf(git_dir, sizeof(git_dir), "%s/.git", UPAC_REPO_CACHE_DIR);

    if (access(git_dir, R_OK) != 0) {
        printf("[upac] Repository not cached, updating...\n");
        fflush(stdout);
        char rm_cmd[2048];
        snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s'", UPAC_REPO_CACHE_DIR);
        int rm_ret = system(rm_cmd);
        (void)rm_ret;
        if (upac_update_db() != 0) return NULL;
    }

    char *build_file = find_build_file(UPAC_REPO_CACHE_DIR, pkg_path);
    if (!build_file) {
        fprintf(stderr, "[upac] Package '%s' not found in repository\n", pkg_path);
        fflush(stderr);
        return NULL;
    }

    return upac_parse_build_file(build_file);
}

static int levenshtein(const char *s1, const char *s2) {
    size_t len1 = strlen(s1);
    size_t len2 = strlen(s2);

    if (len1 > 255) len1 = 255;
    if (len2 > 255) len2 = 255;

    uint16_t v0[257] __attribute__((aligned(32)));
    uint16_t v1[257] __attribute__((aligned(32)));

    for (size_t i = 0; i <= len2; i++) v0[i] = (uint16_t)i;

    for (size_t i = 0; i < len1; i++) {
        v1[0] = (uint16_t)(i + 1);
        unsigned char c1 = (unsigned char)tolower((unsigned char)s1[i]);

        for (size_t j = 0; j < len2; j++) {
            size_t cost = (c1 == (unsigned char)tolower((unsigned char)s2[j])) ? 0 : 1;

            uint16_t del = v1[j] + 1;
            uint16_t ins = v0[j + 1] + 1;
            uint16_t sub = v0[j] + (uint16_t)cost;

            uint16_t min = del < ins ? del : ins;
            v1[j + 1] = min < sub ? min : sub;
        }

        __builtin_memcpy(v0, v1, (len2 + 1) * sizeof(uint16_t));
    }
    return v0[len2];
}

int upac_search_repo(const char *query) {
    if (access(UPAC_REPO_CACHE_DIR, R_OK) != 0) {
        if (upac_update_db() != 0) return -1;
    }

    printf("[upac] Searching repository for '%s':\n", query);

    DIR *repo_dir = opendir(UPAC_REPO_CACHE_DIR);
    if (!repo_dir) {
        fprintf(stderr, "[upac] Cannot open repository directory\n");
        return -1;
    }

    struct dirent *cat_entry;
    int found = 0;

    while ((cat_entry = readdir(repo_dir)) != NULL) {
        if (cat_entry->d_name[0] == '.') continue;

        char cat_path[1024];
        snprintf(cat_path, sizeof(cat_path), "%s/%s", UPAC_REPO_CACHE_DIR, cat_entry->d_name);

        struct stat st;
        if (stat(cat_path, &st) == 0 && S_ISDIR(st.st_mode)) {
            DIR *pkg_dir = opendir(cat_path);
            if (!pkg_dir) continue;

            struct dirent *pkg_entry;
            while ((pkg_entry = readdir(pkg_dir)) != NULL) {
                size_t len = strlen(pkg_entry->d_name);
                if (len < 6 || strcmp(pkg_entry->d_name + len - 6, ".build") != 0) continue;

                char pkg_name[256];
                memcpy(pkg_name, pkg_entry->d_name, len - 6);
                pkg_name[len - 6] = '\0';

                int dist = levenshtein(query, pkg_name);
                int max_dist = (int)strlen(query) > 3 ? 2 : 1;

                if (dist <= max_dist || strcasestr(pkg_name, query) != NULL) {
                    printf("  %s/%s\n", cat_entry->d_name, pkg_name);
                    found = 1;
                }
            }
            closedir(pkg_dir);
        }
    }
    closedir(repo_dir);

    if (!found) printf("  (no matches)\n");

    return 0;
}
