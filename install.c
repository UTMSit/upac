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

int upac_resolve_deps(Package *pkg) {
    for (int i = 0; i < pkg->dep_count; i++) {
        if (pkg->depends[i][0] == '\0') continue;

        InstalledPackage installed;
        if (upac_db_find(pkg->depends[i], &installed) != 0) {
            printf("[upac] Dependency not installed: %s\n", pkg->depends[i]);

            char dep_path[512];
            snprintf(dep_path, sizeof(dep_path), "core/%s", pkg->depends[i]);

            Package *dep = upac_load_repo_package(dep_path);
            if (!dep) {
                fprintf(stderr, "[upac] Cannot find dependency: %s\n", pkg->depends[i]);
                return -1;
            }

            if (upac_install_package(dep, "/") != 0) {
                upac_free_package(dep);
                return -1;
            }

            upac_free_package(dep);
        }
    }
    return 0;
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

int upac_install_package(Package *pkg, const char *install_dir) {
    if (geteuid() != 0) {
        fprintf(stderr, "[upac] Must be run as root to install packages\n");
        return -1;
    }

    upac_db_init();

    if (upac_resolve_deps(pkg) != 0) return -1;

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
        if (upac_fetch_source(pkg, build_dir) != 0) return -1;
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

    // Create timestamp before installation
    char timestamp_path[512];
    snprintf(timestamp_path, sizeof(timestamp_path), "/tmp/upac-install-%s", pkg->name);

    char touch_cmd[1024];
    snprintf(touch_cmd, sizeof(touch_cmd), "touch '%s'", timestamp_path);
    if (system(touch_cmd) != 0) {
        fprintf(stderr, "[upac] Warning: failed to create timestamp\n");
    }

    printf("[upac] Installing %s-%s to %s\n", pkg->name, pkg->version, install_dir);

    if (upac_copy_tree(staging_dir, install_dir, NULL) != 0) {
        fprintf(stderr, "[upac] Failed to copy files\n");
        return -1;
    }

    // Find newly installed files using timestamp
    FILE *file_list = fopen(files_list_path, "w");
    if (!file_list) {
        fprintf(stderr, "[upac] Cannot create file list: %s\n", files_list_path);
        return -1;
    }

    char find_cmd[4096];
    snprintf(find_cmd, sizeof(find_cmd),
             "find /bin /usr/bin /sbin /usr/sbin /lib /usr/lib /lib64 /usr/lib64 /etc /var -newer '%s' -type f -o -newer '%s' -type l 2>/dev/null",
             timestamp_path, timestamp_path);

    FILE *find_fp = popen(find_cmd, "r");
    if (find_fp) {
        char line[1024];
        while (fgets(line, sizeof(line), find_fp)) {
            fprintf(file_list, "%s", line);
        }
        pclose(find_fp);
    }

    fclose(file_list);

    // Remove timestamp
    char rm_timestamp_cmd[1024];
    snprintf(rm_timestamp_cmd, sizeof(rm_timestamp_cmd), "rm -f '%s'", timestamp_path);
    if (system(rm_timestamp_cmd) != 0) {
        fprintf(stderr, "[upac] Warning: failed to remove timestamp\n");
    }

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
