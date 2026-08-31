#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <ctype.h>
#include "upac.h"

int is_valid_pkg_name(const char *name) {
    if (!name || !*name) return 0;
    for (const char *p = name; *p; p++) {
        if (!isalnum(*p) && *p != '-' && *p != '_') return 0;
    }
    return 1;
}

static char *strip_quotes(char *str) {
    if (!str) return str;

    size_t len = strlen(str);
    if (len == 0) return str;

    char *start = str;
    char *end = str + len - 1;

    while (*start == '"' || *start == '\'') start++;
    while (end > start && (*end == '"' || *end == '\'')) end--;

    if (end < start) {
        *start = '\0';
        return start;
    }

    *(end + 1) = '\0';
    return start;
}

static char *trim(char *str) {
    if (!str) return str;
    while (*str == ' ' || *str == '\t' || *str == '\r' || *str == '\n') str++;
    char *end = str + strlen(str) - 1;
    while (end > str && (*end == ' ' || *end == '\t' || *end == '\r' || *end == '\n')) end--;
    *(end + 1) = '\0';
    return str;
}

static void expand_url(const char *src, const char *version, char *dst, size_t dst_size) {
    const char *token = "${VERSION}";
    size_t token_len = strlen(token);
    size_t ver_len = strlen(version);
    size_t remaining = dst_size - 1;

    while (*src && remaining > 0) {
        if (strncmp(src, token, token_len) == 0) {
            size_t to_copy = ver_len < remaining ? ver_len : remaining;
            memcpy(dst, version, to_copy);
            dst += to_copy;
            remaining -= to_copy;
            src += token_len;
        } else {
            *dst++ = *src++;
            remaining--;
        }
    }
    *dst = '\0';
}

int compare_versions(const char *v1, const char *v2) {
    char *v1_copy = strdup(v1);
    char *v2_copy = strdup(v2);

    char *v1_save = v1_copy;
    char *v2_save = v2_copy;

    char *tok1 = strsep(&v1_copy, ".");
    char *tok2 = strsep(&v2_copy, ".");

    int result = 0;
    while (tok1 || tok2) {
        int n1 = tok1 ? atoi(tok1) : 0;
        int n2 = tok2 ? atoi(tok2) : 0;

        if (n1 < n2) { result = -1; break; }
        if (n1 > n2) { result = 1; break; }

        tok1 = tok1 ? strsep(&v1_copy, ".") : NULL;
        tok2 = tok2 ? strsep(&v2_copy, ".") : NULL;
    }

    free(v1_save);
    free(v2_save);
    return result;
}

int version_satisfies(const char *installed, const char *required, const char *op) {
    if (!op || op[0] == '\0' || strcmp(op, "=") == 0) {
        return compare_versions(installed, required) == 0;
    }
    if (strcmp(op, ">=") == 0) {
        return compare_versions(installed, required) >= 0;
    }
    if (strcmp(op, "<=") == 0) {
        return compare_versions(installed, required) <= 0;
    }
    if (strcmp(op, ">") == 0) {
        return compare_versions(installed, required) > 0;
    }
    if (strcmp(op, "<") == 0) {
        return compare_versions(installed, required) < 0;
    }
    if (strcmp(op, "!=") == 0) {
        return compare_versions(installed, required) != 0;
    }
    if (strcmp(op, "~") == 0) {
        if (compare_versions(installed, required) < 0) return 0;

        char req_major[64];
        const char *dot = strchr(required, '.');
        if (!dot) return compare_versions(installed, required) == 0;

        size_t mlen = (size_t)(dot - required);
        if (mlen >= sizeof(req_major)) mlen = sizeof(req_major) - 1;
        memcpy(req_major, required, mlen);
        req_major[mlen] = '\0';

        char next_major[64];
        int m = atoi(req_major);
        snprintf(next_major, sizeof(next_major), "%d", m + 1);
        return compare_versions(installed, next_major) < 0;
    }
    return compare_versions(installed, required) == 0;
}

static int is_version_char(char c) {
    return (c >= '0' && c <= '9') || c == '.';
}

static int resolve_latest_version(const char *name, const char *url_template, char *resolved_version, char *resolved_ext, size_t buf_size) {
    (void)buf_size;

    char list_url[4096];
    char list_file[1024];

    snprintf(list_file, sizeof(list_file), "/tmp/upac-list-%s.html", name);

    const char *pattern = strstr(url_template, "${VERSION}");
    if (!pattern) return -1;

    size_t prefix_len = pattern - url_template;
    if (prefix_len > 2048) return -1;

    char dir_url[2048];
    memcpy(dir_url, url_template, prefix_len);
    dir_url[prefix_len] = '\0';

    char *last_slash = strrchr(dir_url, '/');
    if (!last_slash) return -1;

    if (strstr(url_template, "ftp.gnu.org")) {
        *last_slash = '\0';
        snprintf(list_url, sizeof(list_url), "%s/", dir_url);
    } else if (strstr(url_template, "github.com")) {
        char *archive_pos = strstr(dir_url, "/archive/");
        if (archive_pos) {
            *archive_pos = '\0';
            snprintf(list_url, sizeof(list_url), "%s/releases", dir_url);
        } else {
            return -1;
        }
    } else {
        return -1;
    }

    printf("[upac] Fetching version list from %s\n", list_url);
    fflush(stdout);

    char cmd[8192];
    snprintf(cmd, sizeof(cmd), "curl -fL -s -o '%s' '%s'", list_file, list_url);

    if (system(cmd) != 0) {
        fprintf(stderr, "[upac] Failed to fetch version list\n");
        unlink(list_file);
        return -1;
    }

    FILE *fp = fopen(list_file, "r");
    if (!fp) {
        fprintf(stderr, "[upac] Cannot open version list\n");
        unlink(list_file);
        return -1;
    }

    fseek(fp, 0, SEEK_END);
    long fsize = ftell(fp);
    fseek(fp, 0, SEEK_SET);

    char *content = malloc(fsize + 1);
    if (!content) {
        fclose(fp);
        unlink(list_file);
        return -1;
    }

    size_t bytes_read = fread(content, 1, fsize, fp);
    if (bytes_read != (size_t)fsize) {
        free(content);
        fclose(fp);
        unlink(list_file);
        return -1;
    }
    content[fsize] = '\0';
    fclose(fp);

    char latest[256] = {0};
    char latest_ext[32] = {0};

    if (strstr(list_url, "ftp.gnu.org")) {
        char search_prefix[512];
        snprintf(search_prefix, sizeof(search_prefix), "href=\"%s-", name);

        char *pos = content;
        while ((pos = strstr(pos, search_prefix)) != NULL) {
            char *href_start = pos + 6;
            char *href_end = strchr(href_start, '"');
            if (!href_end) continue;

            size_t href_len = href_end - href_start;
            char *href = malloc(href_len + 1);
            if (!href) {
                pos = href_end;
                continue;
            }
            memcpy(href, href_start, href_len);
            href[href_len] = '\0';

            char *ver_start = href + strlen(name) + 1;

            if (is_version_char(*ver_start)) {
                char ver[256];
                size_t ver_len = 0;
                char *p = ver_start;

                while (*p && is_version_char(*p) && ver_len < 255) {
                    ver[ver_len++] = *p++;
                }
                ver[ver_len] = '\0';

                while (ver_len > 0 && ver[ver_len - 1] == '.') {
                    ver[--ver_len] = '\0';
                }

                if (ver_len > 0) {
                    const char *ext = NULL;
                    if (strstr(href, ".tar.xz")) ext = ".tar.xz";
                    else if (strstr(href, ".tar.bz2")) ext = ".tar.bz2";
                    else if (strstr(href, ".tar.gz")) ext = ".tar.gz";
                    else if (strstr(href, ".tar")) ext = ".tar";

                    if (ext) {
                        if (latest[0] == '\0' || compare_versions(ver, latest) > 0) {
                            memcpy(latest, ver, ver_len + 1);
                            strncpy(latest_ext, ext, sizeof(latest_ext) - 1);
                            latest_ext[sizeof(latest_ext) - 1] = '\0';
                        }
                    }
                }
            }

            free(href);
            pos = href_end;
        }
    } else if (strstr(list_url, "github.com/releases")) {
        char *pos = content;
        while ((pos = strstr(pos, "/releases/tag/")) != NULL) {
            pos += 14;

            if (*pos == 'v') pos++;

            char ver[256];
            size_t ver_len = 0;

            while (*pos && *pos != '"' && *pos != '\'' && *pos != '/' && ver_len < 255) {
                ver[ver_len++] = *pos++;
            }
            ver[ver_len] = '\0';

            if (ver_len > 0 && !strstr(ver, "alpha") &&
                !strstr(ver, "beta") && !strstr(ver, "rc") && !strstr(ver, "pre")) {
                if (latest[0] == '\0' || compare_versions(ver, latest) > 0) {
                    memcpy(latest, ver, ver_len + 1);
                    strcpy(latest_ext, ".tar.gz");
                }
            }
        }
    }

    free(content);
    unlink(list_file);

    if (latest[0] == '\0') {
        fprintf(stderr, "[upac] Could not resolve latest version for %s\n", name);
        return -1;
    }

    printf("[upac] Resolved version: %s (ext: %s)\n", latest, latest_ext);
    memcpy(resolved_version, latest, strlen(latest) + 1);
    memcpy(resolved_ext, latest_ext, strlen(latest_ext) + 1);

    return 0;
}

static void parse_dep_string(const char *raw, Dependency *dep) {
    memset(dep, 0, sizeof(Dependency));

    char buf[320];
    strncpy(buf, raw, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';

    const char *ops[] = {">=", "<=", "!=", ">", "<", "=", "~"};
    int oplen[] = {2, 2, 2, 1, 1, 1, 1};
    int found_op = -1;
    char *op_pos = NULL;

    for (int i = 0; i < 7; i++) {
        char *p = strstr(buf, ops[i]);
        if (p) {
            if (!op_pos || p < op_pos) {
                op_pos = p;
                found_op = i;
            }
        }
    }

    if (op_pos) {
        size_t nlen = (size_t)(op_pos - buf);
        if (nlen >= sizeof(dep->name)) nlen = sizeof(dep->name) - 1;
        memcpy(dep->name, buf, nlen);
        dep->name[nlen] = '\0';

        if (!is_valid_pkg_name(dep->name)) {
            fprintf(stderr, "[upac] Invalid dependency name: %s\n", dep->name);
            dep->name[0] = '\0';
            return;
        }

        strncpy(dep->op, ops[found_op], oplen[found_op]);
        dep->op[oplen[found_op]] = '\0';

        char *vstart = op_pos + oplen[found_op];
        strncpy(dep->version, vstart, sizeof(dep->version) - 1);
        dep->version[sizeof(dep->version) - 1] = '\0';
    } else {
        size_t len = strlen(buf);
        if (len >= sizeof(dep->name)) len = sizeof(dep->name) - 1;
        memcpy(dep->name, buf, len);
        dep->name[len] = '\0';

        if (!is_valid_pkg_name(dep->name)) {
            fprintf(stderr, "[upac] Invalid dependency name: %s\n", dep->name);
            dep->name[0] = '\0';
        }
    }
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

        if (!in_script) {
            if (strncmp(line, "build()", 7) == 0 || strncmp(line, "install()", 9) == 0 || strncmp(line, "upac_install()", 14) == 0) {
                in_script = 1;
            }
        }

        if (in_script) {
            size_t len = strlen(line);
            if (script_pos + len + 2 < sizeof(pkg->build_script)) {
                memcpy(pkg->build_script + script_pos, line, len);
                script_pos += len;
                pkg->build_script[script_pos++] = '\n';
                pkg->build_script[script_pos] = '\0';
            }
            continue;
        }

        char *eq = strchr(line, '=');
        if (!eq) continue;

        *eq = '\0';
        char *key = trim(strip_quotes(line));
        char *value = trim(strip_quotes(eq + 1));

        if (strcmp(key, "NAME") == 0) {
            if (!is_valid_pkg_name(value)) {
                fprintf(stderr, "[upac] Invalid package name: %s\n", value);
                upac_free_package(pkg);
                fclose(fp);
                return NULL;
            }
            size_t len = strlen(value);
            if (len >= sizeof(pkg->name)) len = sizeof(pkg->name) - 1;
            memcpy(pkg->name, value, len);
            pkg->name[len] = '\0';
        } else if (strcmp(key, "VERSION") == 0) {
            size_t len = strlen(value);
            if (len >= sizeof(pkg->version)) len = sizeof(pkg->version) - 1;
            memcpy(pkg->version, value, len);
            pkg->version[len] = '\0';
        } else if (strcmp(key, "REVISION") == 0) {
            pkg->revision = atoi(value);
        } else if (strcmp(key, "URL") == 0) {
            fflush(stdout);
            if (strcmp(value, "") != 0) {
                size_t len = strlen(value);
                if (len >= sizeof(pkg->url)) len = sizeof(pkg->url) - 1;
                memcpy(pkg->url, value, len);
                pkg->url[len] = '\0';
                fflush(stdout);
            }
        } else if (strcmp(key, "DEPENDS") == 0) {
            if (strcmp(value, "") != 0) {
                char deps[2048];
                size_t len = strlen(value);
                if (len >= sizeof(deps)) len = sizeof(deps) - 1;
                memcpy(deps, value, len);
                deps[len] = '\0';

                char *token = strtok(deps, " ");
                while (token && pkg->dep_count < 16) {
                    token = trim(strip_quotes(token));
                    size_t tlen = strlen(token);
                    if (tlen > 0) {
                        parse_dep_string(token, &pkg->depends[pkg->dep_count]);
                        if (pkg->depends[pkg->dep_count].name[0] != '\0') {
                            pkg->dep_count++;
                        }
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

static int exec_cmd(const char *file, char *const argv[]) {
    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        execvp(file, argv);
        _exit(127);
    }
    int status;
    waitpid(pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

static void normalize_github_url(const char *src, char *dst, size_t dst_size) {
    const char *archive_pos = strstr(src, "/archive/");
    if (archive_pos && strstr(src, "github.com")) {
        size_t prefix_len = archive_pos - src;
        const char *ext = strrchr(archive_pos, '.');
        if (ext) {
            size_t total_len = prefix_len + strlen("/archive/HEAD") + strlen(ext);
            if (total_len < dst_size - 1) {
                memcpy(dst, src, prefix_len);
                snprintf(dst + prefix_len, dst_size - prefix_len, "/archive/HEAD%s", ext);
                return;
            }
        }
    }
    strncpy(dst, src, dst_size - 1);
    dst[dst_size - 1] = '\0';
}

int upac_fetch_source(Package *pkg, const char *dest_dir) {
    if (pkg->url[0] == '\0') {
        printf("[upac] No URL specified, skipping download\n");
        fflush(stdout);
        return 0;
    }

    if (strcmp(pkg->version, "latest") == 0 && strstr(pkg->url, "${VERSION}")) {
        char resolved_version[256];
        char resolved_ext[32];
        if (resolve_latest_version(pkg->name, pkg->url, resolved_version, resolved_ext, sizeof(resolved_version)) != 0) {
            fprintf(stderr, "[upac] Failed to resolve latest version\n");
            fflush(stderr);
            return -1;
        }
        strncpy(pkg->version, resolved_version, sizeof(pkg->version) - 1);
        pkg->version[sizeof(pkg->version) - 1] = '\0';
    }

    char normalized_url[16384];
    normalize_github_url(pkg->url, normalized_url, sizeof(normalized_url));

    char final_url[16384];
    expand_url(normalized_url, pkg->version, final_url, sizeof(final_url));

    mkdir(dest_dir, 0755);

    const char *filename = strrchr(final_url, '/');
    filename = filename ? filename + 1 : "source.tar.gz";

    char dest_path[1024];
    snprintf(dest_path, sizeof(dest_path), "%s/%s", dest_dir, filename);

    if (access(dest_path, R_OK) == 0) {
        printf("[upac] Source already downloaded: %s\n", filename);
        fflush(stdout);
        return 0;
    }

    printf("[upac] Downloading %s\n", final_url);
    fflush(stdout);

    char *curl_argv[] = {
        "curl", "-fL", "-o", dest_path, final_url, NULL
    };

    if (exec_cmd("curl", curl_argv) != 0) {
        fprintf(stderr, "[upac] Failed to download source\n");
        fflush(stderr);
        unlink(dest_path);
        return -1;
    }

    FILE *fp = fopen(dest_path, "rb");
    if (fp) {
        char header[16];
        size_t bytes = fread(header, 1, sizeof(header) - 1, fp);
        header[bytes] = '\0';
        fclose(fp);

        if (strstr(header, "<!DOCTYPE") || strstr(header, "<html")) {
            fprintf(stderr, "[upac] Downloaded file is HTML error page, not an archive\n");
            fflush(stderr);
            unlink(dest_path);
            return -1;
        }
    }

    printf("[upac] Extracting %s\n", filename);
    fflush(stdout);

    char *tar_argv[6] = { (char *)"tar", NULL, (char *)dest_path, (char *)"-C", (char *)dest_dir, NULL };
    char *unzip_argv[7] = { (char *)"unzip", (char *)"-q", (char *)"-o", (char *)dest_path, (char *)"-d", (char *)dest_dir, NULL };
    int ret = -1;

    if (strstr(filename, ".zip") != NULL) {
        ret = exec_cmd("unzip", unzip_argv);
    } else if (strstr(filename, ".tar.xz") != NULL) {
        tar_argv[1] = "-xJf";
        ret = exec_cmd("tar", tar_argv);
    } else if (strstr(filename, ".tar.bz2") != NULL || strstr(filename, ".tbz2") != NULL) {
        tar_argv[1] = "-xjf";
        ret = exec_cmd("tar", tar_argv);
    } else if (strstr(filename, ".tar.gz") != NULL || strstr(filename, ".tgz") != NULL) {
        tar_argv[1] = "-xzf";
        ret = exec_cmd("tar", tar_argv);
    } else if (strstr(filename, ".tar") != NULL) {
        tar_argv[1] = "-xf";
        ret = exec_cmd("tar", tar_argv);
    } else {
        fprintf(stderr, "[upac] Unknown archive format: %s\n", filename);
        fflush(stderr);
        return -1;
    }

    if (ret != 0) {
        fprintf(stderr, "[upac] Failed to extract source\n");
        fflush(stderr);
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
