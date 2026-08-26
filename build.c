#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include "upac.h"

static char *strip_quotes(char *str) {
    if (!str) return str;

    char *start = str;
    char *end = str + strlen(str) - 1;

    while (*start == '"' || *start == '\'') start++;
    while (end > start && (*end == '"' || *end == '\'')) end--;

    *(end + 1) = '\0';
    return start;
}

Package *upac_parse_build_file(const char *path) {
    FILE *fp = fopen(path, "r");
    if (!fp) {
        perror("[upac] cannot open build file");
        return NULL;
    }

    Package *pkg = calloc(1, sizeof(Package));
    if (!pkg) {
        fclose(fp);
        return NULL;
    }

    char line[4096];
    int in_script = 0;
    size_t script_pos = 0;

    while (fgets(line, sizeof(line), fp)) {
        line[strcspn(line, "\n")] = '\0';

        // Check if we reached script section (build() or install())
        if (!in_script) {
            if (strncmp(line, "build()", 7) == 0 || strncmp(line, "install()", 9) == 0) {
                in_script = 1;
            }
        }

        if (in_script) {
            size_t len = strlen(line);
            if (script_pos + len + 2 < sizeof(pkg->build_script)) {
                strcpy(pkg->build_script + script_pos, line);
                script_pos += len;
                pkg->build_script[script_pos++] = '\n';
                pkg->build_script[script_pos] = '\0';
            }
            continue;
        }

        // Parse key=value lines before script section
        char *eq = strchr(line, '=');
        if (!eq) continue;

        *eq = '\0';
        char *key = strip_quotes(line);
        char *value = strip_quotes(eq + 1);

        if (strcmp(key, "NAME") == 0) {
            strncpy(pkg->name, value, sizeof(pkg->name) - 1);
        } else if (strcmp(key, "VERSION") == 0) {
            strncpy(pkg->version, value, sizeof(pkg->version) - 1);
        } else if (strcmp(key, "REVISION") == 0) {
            pkg->revision = atoi(value);
        } else if (strcmp(key, "URL") == 0) {
            if (strcmp(value, "") != 0) {
                strncpy(pkg->url, value, sizeof(pkg->url) - 1);
            }
        } else if (strcmp(key, "DEPENDS") == 0) {
            if (strcmp(value, "") != 0) {
                char deps[1024];
                strncpy(deps, value, sizeof(deps) - 1);
                deps[sizeof(deps) - 1] = '\0';

                char *token = strtok(deps, " ");
                while (token && pkg->dep_count < 16) {
                    token = strip_quotes(token);
                    if (strlen(token) > 0) {
                        strncpy(pkg->depends[pkg->dep_count++], token, 255);
                    }
                    token = strtok(NULL, " ");
                }
            }
        }
    }

    fclose(fp);

    if (pkg->name[0] == '\0') {
        fprintf(stderr, "[upac] Invalid build file: %s (missing NAME)\n", path);
        upac_free_package(pkg);
        return NULL;
    }

    return pkg;
}

void upac_free_package(Package *pkg) {
    if (pkg) free(pkg);
}

int upac_fetch_source(Package *pkg, const char *dest_dir) {
    if (pkg->url[0] == '\0') {
        printf("[upac] No URL specified, skipping download\n");
        return 0;
    }

    mkdir(dest_dir, 0755);

    char expanded_url[2048];
    char version_token[128];
    snprintf(version_token, sizeof(version_token), "${VERSION}");

    char *pos = strstr(pkg->url, version_token);
    if (pos) {
        size_t prefix_len = pos - pkg->url;
        strncpy(expanded_url, pkg->url, prefix_len);
        expanded_url[prefix_len] = '\0';
        strcat(expanded_url, pkg->version);
        strcat(expanded_url, pos + strlen(version_token));
    } else {
        strncpy(expanded_url, pkg->url, sizeof(expanded_url) - 1);
        expanded_url[sizeof(expanded_url) - 1] = '\0';
    }

    char cmd[8192];
    const char *filename = strrchr(expanded_url, '/');
    filename = filename ? filename + 1 : "source.tar.gz";

    char dest_path[1024];
    snprintf(dest_path, sizeof(dest_path), "%s/%s", dest_dir, filename);

    if (access(dest_path, R_OK) == 0) {
        printf("[upac] Source already downloaded: %s\n", filename);
        return 0;
    }

    printf("[upac] Downloading %s\n", expanded_url);

    // Use curl with -L to follow redirects (GitHub requires this)
    snprintf(cmd, sizeof(cmd), "curl -fL -o '%s' '%s'", dest_path, expanded_url);

    if (system(cmd) != 0) {
        fprintf(stderr, "[upac] Failed to download source\n");
        unlink(dest_path);
        return -1;
    }

    // Verify downloaded file is not HTML error page
    FILE *fp = fopen(dest_path, "rb");
    if (fp) {
        char header[16];
        size_t bytes = fread(header, 1, sizeof(header) - 1, fp);
        header[bytes] = '\0';
        fclose(fp);

        if (strstr(header, "<!DOCTYPE") || strstr(header, "<html")) {
            fprintf(stderr, "[upac] Downloaded file is HTML error page, not an archive\n");
            unlink(dest_path);
            return -1;
        }
    }

    printf("[upac] Extracting %s\n", filename);

    const char *ext = strrchr(filename, '.');
    if (ext && strcmp(ext, ".zip") == 0) {
        snprintf(cmd, sizeof(cmd), "unzip -q -o '%s' -d '%s'", dest_path, dest_dir);
    } else if (strstr(filename, ".tar.xz") != NULL) {
        snprintf(cmd, sizeof(cmd), "tar -xJf '%s' -C '%s'", dest_path, dest_dir);
    } else if (strstr(filename, ".tar.bz2") != NULL || strstr(filename, ".tbz2") != NULL) {
        snprintf(cmd, sizeof(cmd), "tar -xjf '%s' -C '%s'", dest_path, dest_dir);
    } else if (strstr(filename, ".tar.gz") != NULL || strstr(filename, ".tgz") != NULL) {
        snprintf(cmd, sizeof(cmd), "tar -xzf '%s' -C '%s'", dest_path, dest_dir);
    } else if (strstr(filename, ".tar") != NULL) {
        snprintf(cmd, sizeof(cmd), "tar -xf '%s' -C '%s'", dest_path, dest_dir);
    } else {
        fprintf(stderr, "[upac] Unknown archive format: %s\n", filename);
        return -1;
    }

    if (system(cmd) != 0) {
        fprintf(stderr, "[upac] Failed to extract source\n");
        return -1;
    }

    return 0;
}

int upac_build_package(Package *pkg, const char *build_dir) {
    char script_path[768];
    snprintf(script_path, sizeof(script_path), "%s/upac-build.sh", build_dir);

    FILE *fp = fopen(script_path, "w");
    if (!fp) {
        perror("[upac] cannot create build script");
        return -1;
    }

    fprintf(fp, "#!/bin/sh\nset -e\ncd %s\n\n", build_dir);
    fprintf(fp, "%s\n", pkg->build_script);
    fprintf(fp, "\nbuild\n");

    fclose(fp);

    chmod(script_path, 0755);

    printf("[upac] Building %s-%s\n", pkg->name, pkg->version);
    char cmd[2048];
    snprintf(cmd, sizeof(cmd), "cd %s && ./upac-build.sh", build_dir);

    if (system(cmd) != 0) {
        fprintf(stderr, "[upac] Build failed for %s\n", pkg->name);
        return -1;
    }

    return 0;
}
