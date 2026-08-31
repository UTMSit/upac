#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <dirent.h>
#include <errno.h>
#include "upac.h"

static int tx_count = 0;
static int tx_order_count = 0;
static TxNode tx_graph[MAX_TX_NODES];
static int tx_order[MAX_TX_NODES];

int add_to_tx_graph(const char *name, const char *path) {
    for (int i = 0; i < tx_count; i++) {
        if (strcmp(tx_graph[i].name, name) == 0) return i;
    }
    if (tx_count >= MAX_TX_NODES) {
        fprintf(stderr, "[upac] Transaction graph overflow\n");
        return -1;
    }
    int idx = tx_count++;
    strncpy(tx_graph[idx].name, name, sizeof(tx_graph[idx].name) - 1);
    tx_graph[idx].name[sizeof(tx_graph[idx].name) - 1] = '\0';

    if (path) {
        strncpy(tx_graph[idx].path, path, sizeof(tx_graph[idx].path) - 1);
        tx_graph[idx].path[sizeof(tx_graph[idx].path) - 1] = '\0';
    } else {
        tx_graph[idx].path[0] = '\0';
    }

    tx_graph[idx].dep_count = 0;
    tx_graph[idx].visited = 0;
    tx_graph[idx].in_stack = 0;
    return idx;
}

int build_tx_graph_from_pkg(Package *pkg, int *out_idx) {
    int idx = add_to_tx_graph(pkg->name, NULL);
    if (idx < 0) return -1;

    if (tx_graph[idx].visited) {
        *out_idx = idx;
        return 0;
    }

    if (tx_graph[idx].in_stack) {
        fprintf(stderr, "[upac] Circular dependency detected: %s\n", pkg->name);
        return -1;
    }

    tx_graph[idx].in_stack = 1;

    for (int i = 0; i < pkg->dep_count; i++) {
        Dependency *dep = &pkg->depends[i];
        if (dep->name[0] == '\0') continue;

        InstalledPackage installed;
        if (upac_db_find(dep->name, &installed) == 0) {
            if (version_satisfies(installed.version, dep->version, dep->op)) {
                continue;
            }
        }

        char dep_path[512];
        snprintf(dep_path, sizeof(dep_path), "core/%s", dep->name);

        int dep_idx = -1;
        for (int j = 0; j < tx_count; j++) {
            if (strcmp(tx_graph[j].name, dep->name) == 0) {
                dep_idx = j;
                break;
            }
        }

        if (dep_idx < 0) {
            Package *deppkg = upac_load_repo_package(dep_path);
            if (!deppkg) {
                fprintf(stderr, "[upac] Cannot find dependency: %s\n", dep->name);
                return -1;
            }
            if (build_tx_graph_from_pkg(deppkg, &dep_idx) != 0) {
                upac_free_package(deppkg);
                return -1;
            }
            upac_free_package(deppkg);
        } else {
            if (tx_graph[dep_idx].in_stack) {
                fprintf(stderr, "[upac] Circular dependency detected: %s\n", dep->name);
                return -1;
            }
        }

        if (tx_graph[idx].dep_count < 16) {
            tx_graph[idx].dep_indices[tx_graph[idx].dep_count++] = dep_idx;
        }
    }

    tx_graph[idx].in_stack = 0;
    tx_graph[idx].visited = 1;
    tx_order[tx_order_count++] = idx;

    *out_idx = idx;
    return 0;
}

const char *upac_find_file_owner(const char *filepath) {
    static char owner_name[256];
    owner_name[0] = '\0';

    DIR *dir = opendir(UPAC_FILES_DIR);
    if (!dir) return NULL;

    struct dirent *entry;
    while ((entry = readdir(dir)) != NULL) {
        if (entry->d_name[0] == '.') continue;

        char list_path[1024];
        snprintf(list_path, sizeof(list_path), "%s/%s", UPAC_FILES_DIR, entry->d_name);

        FILE *fp = fopen(list_path, "r");
        if (!fp) continue;

        char line[1024];
        int found = 0;
        while (fgets(line, sizeof(line), fp)) {
            line[strcspn(line, "\n")] = '\0';
            if (strcmp(line, filepath) == 0) {
                found = 1;
                break;
            }
        }
        fclose(fp);

        if (found) {
            strncpy(owner_name, entry->d_name, sizeof(owner_name) - 1);
            owner_name[sizeof(owner_name) - 1] = '\0';
            closedir(dir);
            return owner_name;
        }
    }

    closedir(dir);
    return NULL;
}

int upac_copy_tree(const char *src, const char *dst, FILE *file_list) {
    DIR *dir = opendir(src);
    if (!dir) return -1;

    struct dirent *entry;
    char src_path[1024], dst_path[1024];

    while ((entry = readdir(dir)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
            continue;
        }

        snprintf(src_path, sizeof(src_path), "%s/%s", src, entry->d_name);
        snprintf(dst_path, sizeof(dst_path), "%s/%s", dst, entry->d_name);

        struct stat st;
        if (lstat(src_path, &st) == -1) continue;

        if (S_ISDIR(st.st_mode)) {
            mkdir(dst_path, st.st_mode & 07777);
            upac_copy_tree(src_path, dst_path, file_list);
        } else if (S_ISREG(st.st_mode)) {
            struct stat dst_st;
            if (lstat(dst_path, &dst_st) == 0) {
                const char *owner = upac_find_file_owner(dst_path);
                if (owner && owner[0] != '\0') {
                    char current_pkg[256];
                    char *slash = strrchr((char *)file_list, '/');
                    if (slash) {
                        strncpy(current_pkg, slash + 1, sizeof(current_pkg) - 1);
                        current_pkg[sizeof(current_pkg) - 1] = '\0';
                    }
                    if (!owner || strcmp(owner, current_pkg) != 0) {
                        fprintf(stderr, "[upac] Conflict: %s owned by %s\n", dst_path, owner);
                    }
                }
            }

            FILE *in = fopen(src_path, "rb");
            FILE *out = fopen(dst_path, "wb");

            if (in && out) {
                char buf[8192];
                size_t n;
                while ((n = fread(buf, 1, sizeof(buf), in)) > 0) {
                    fwrite(buf, 1, n, out);
                }
                chmod(dst_path, st.st_mode & 07777);

                if (file_list) {
                    fprintf(file_list, "%s\n", dst_path);
                }
            }

            if (in) fclose(in);
            if (out) fclose(out);
        } else if (S_ISLNK(st.st_mode)) {
            char link_target[1024];
            ssize_t len = readlink(src_path, link_target, sizeof(link_target) - 1);
            if (len > 0) {
                link_target[len] = '\0';
                struct stat dst_st;
                if (lstat(dst_path, &dst_st) == 0) {
                    const char *owner = upac_find_file_owner(dst_path);
                    if (owner && owner[0] != '\0') {
                        char current_pkg[256];
                        char *slash = strrchr((char *)file_list, '/');
                        if (slash) {
                            strncpy(current_pkg, slash + 1, sizeof(current_pkg) - 1);
                            current_pkg[sizeof(current_pkg) - 1] = '\0';
                        }
                        if (!owner || strcmp(owner, current_pkg) != 0) {
                            fprintf(stderr, "[upac] Conflict: %s owned by %s\n", dst_path, owner);
                        }
                    }
                    unlink(dst_path);
                }
                if (symlink(link_target, dst_path) != 0) {
                    fprintf(stderr, "[upac] Warning: cannot create symlink %s\n", dst_path);
                }
                if (file_list) {
                    fprintf(file_list, "%s\n", dst_path);
                }
            }
        }
    }

    closedir(dir);
    return 0;
}

int upac_install_single_package(Package *pkg, const char *install_dir) {

    if (geteuid() != 0) {
        fprintf(stderr, "[upac] Must be run as root to install packages\n");
        return -1;
    }

    upac_db_init();

    char build_dir[512];
    snprintf(build_dir, sizeof(build_dir), UPAC_BUILD_DIR "/%s-%s", pkg->name, pkg->version);

    char staging_dir[512];
    snprintf(staging_dir, sizeof(staging_dir), UPAC_STAGING_DIR "/%s-%s", pkg->name, pkg->version);

    mkdir_p(UPAC_BUILD_DIR);
    mkdir_p(UPAC_STAGING_DIR);

    char rm_cmd[2048];
    snprintf(rm_cmd, sizeof(rm_cmd), "rm -rf '%s' '%s'", build_dir, staging_dir);
    if (system(rm_cmd) != 0) {
        fprintf(stderr, "[upac] Warning: failed to clean build/staging dirs\n");
    }

    mkdir_p(build_dir);
    mkdir_p(staging_dir);

    chmod(build_dir, 0777);
    chmod(staging_dir, 0777);

    if (pkg->url[0] != '\0') {
        if (upac_fetch_source(pkg, build_dir) != 0) {
            fprintf(stderr, "[upac] Failed to fetch source for %s\n", pkg->name);
            return -1;
        }
    }

    int njobs = sysconf(_SC_NPROCESSORS_ONLN);
    if (njobs < 1) njobs = 1;

    if (pkg->build_script[0] != '\0') {
        char script_path[768];
        snprintf(script_path, sizeof(script_path), "%s/upac-build-install.sh", build_dir);

        FILE *fp = fopen(script_path, "w");
        if (!fp) {
            perror("[upac] cannot create build script");
            return -1;
        }

        fprintf(fp, "#!/bin/sh\nset -e\n\n");
        fprintf(fp, "export UPAC_JOBS=%d\n", njobs);
        fprintf(fp, "EXTRACTED_DIR=$(find %s -maxdepth 1 -mindepth 1 -type d | head -1)\n", build_dir);
        fprintf(fp, "if [ -z \"$EXTRACTED_DIR\" ]; then\n");
        fprintf(fp, "    echo '[upac] No extracted directory found, using build_dir'\n");
        fprintf(fp, "    cd %s\n", build_dir);
        fprintf(fp, "else\n");
        fprintf(fp, "    echo \"[upac] Found extracted directory: $EXTRACTED_DIR\"\n");
        fprintf(fp, "    cd \"$EXTRACTED_DIR\"\n");
        fprintf(fp, "fi\n\n");
        fprintf(fp, "%s\n", pkg->build_script);
        fprintf(fp, "\nbuild\n");
        fprintf(fp, "\nif type upac_install >/dev/null 2>&1; then\n");
        fprintf(fp, "    upac_install '%s'\n", staging_dir);
        fprintf(fp, "else\n");
        fprintf(fp, "    install '%s'\n", staging_dir);
        fprintf(fp, "fi\n");

        fclose(fp);
        chmod(script_path, 0755);

        printf("[upac] Building %s-%s (%d jobs)\n", pkg->name, pkg->version, njobs);
        fflush(stdout);
        char cmd[2048];
        snprintf(cmd, sizeof(cmd), "cd %s && ./upac-build-install.sh", build_dir);

        if (system(cmd) != 0) {
            fprintf(stderr, "[upac] Build/install failed for %s\n", pkg->name);
            return -1;
        }
    }

    mkdir_p(UPAC_FILES_DIR);

    char files_list_path[768];
    snprintf(files_list_path, sizeof(files_list_path), UPAC_FILES_DIR "/%s", pkg->name);

    printf("[upac] Installing %s-%s to %s\n", pkg->name, pkg->version, install_dir);
    fflush(stdout);

    FILE *file_list = fopen(files_list_path, "w");
    if (!file_list) {
        fprintf(stderr, "[upac] Cannot create file list: %s\n", files_list_path);
        return -1;
    }

    if (upac_copy_tree(staging_dir, install_dir, file_list) != 0) {
        fprintf(stderr, "[upac] Failed to copy files\n");
        fclose(file_list);
        unlink(files_list_path);
        return -1;
    }

    fclose(file_list);

    InstalledPackage installed;
    snprintf(installed.name, sizeof(installed.name), "%s", pkg->name);
    snprintf(installed.version, sizeof(installed.version), "%s", pkg->version);
    installed.revision = pkg->revision;
    snprintf(installed.install_path, sizeof(installed.install_path), "%s", install_dir);

    if (upac_db_add(&installed) != 0) {
        fprintf(stderr, "[upac] Failed to update database\n");
        return -1;
    }

    printf("[upac] Installed %s-%s-r%d\n", pkg->name, pkg->version, pkg->revision);
    return 0;
}

int upac_install_package(Package *pkg, const char *install_dir) {
    if (geteuid() != 0) {
        fprintf(stderr, "[upac] Must be run as root to install packages\n");
        return -1;
    }

    upac_db_init();

    int db_lock_fd = upac_lock_db();
    if (db_lock_fd < 0) {
        fprintf(stderr, "[upac] Failed to lock database\n");
        return -1;
    }

    tx_count = 0;
    tx_order_count = 0;
    memset(tx_graph, 0, sizeof(tx_graph));

    int root_idx = -1;
    if (build_tx_graph_from_pkg(pkg, &root_idx) != 0) {
        upac_unlock_db(db_lock_fd);
        return -1;
    }

    for (int i = 0; i < tx_order_count; i++) {
        int idx = tx_order[i];
        TxNode *node = &tx_graph[idx];

        if (strcmp(node->name, pkg->name) == 0) {
            if (upac_install_single_package(pkg, install_dir) != 0) {
                upac_unlock_db(db_lock_fd);
                return -1;
            }
        } else {
            char dep_path[512];
            snprintf(dep_path, sizeof(dep_path), "core/%s", node->name);

            Package *deppkg = upac_load_repo_package(dep_path);
            if (!deppkg) {
                fprintf(stderr, "[upac] Failed to load dependency %s\n", node->name);
                upac_unlock_db(db_lock_fd);
                return -1;
            }
            if (upac_install_single_package(deppkg, "/") != 0) {
                upac_free_package(deppkg);
                upac_unlock_db(db_lock_fd);
                return -1;
            }
            upac_free_package(deppkg);
        }
    }

    upac_unlock_db(db_lock_fd);
    return 0;
}

int upac_install_repo(const char *pkg_path) {
    if (geteuid() != 0) {
        fprintf(stderr, "[upac] Must be run as root to install packages\n");
        return -1;
    }

    Package *pkg = upac_load_repo_package(pkg_path);
    if (!pkg) return -1;

    int ret = upac_install_package(pkg, "/");
    upac_free_package(pkg);
    return ret;
}

int upac_install_local(const char *pkg_name) {
    if (geteuid() != 0) {
        fprintf(stderr, "[upac] Must be run as root to install packages\n");
        return -1;
    }

    char path[1024];
    snprintf(path, sizeof(path), UPAC_LOCAL_DIR "/%s.build", pkg_name);

    if (access(path, R_OK) != 0) {
        fprintf(stderr, "[upac] Local package '%s' not found\n", pkg_name);
        return -1;
    }

    Package *pkg = upac_parse_build_file(path);
    if (!pkg) return -1;

    int ret = upac_install_package(pkg, "/");
    upac_free_package(pkg);
    return ret;
}

int upac_list(void) {
    upac_db_init();

    InstalledPackage *list;
    int count;

    if (upac_db_list_all(&list, &count) != 0 || count == 0) {
        printf("[upac] No packages installed\n");
        return 0;
    }

    printf("Installed packages (%d):\n", count);
    for (int i = 0; i < count; i++) {
        printf("  %s-%s-r%d\n", list[i].name, list[i].version, list[i].revision);
    }

    return 0;
}
