#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include "config.h"
#include "upac.h"

static void print_usage(void) {
    printf("upac " UPAC_VERSION " - comrun7 package manager\n");
    printf("\n");
    printf("Usage:\n");
    printf("  upac ogr:<category>/<package>   Install from official repo\n");
    printf("  upac local:<package>            Install from local build file\n");
    printf("  upac -r <package>               Remove package\n");
    printf("  upac -U [package]               Update all or specific package\n");
    printf("  upac -s ogr:<query>             Search official repo (fuzzy)\n");
    printf("  upac -s local:<query>           Search local packages\n");
    printf("  upac -l                         List installed packages\n");
    printf("  upac -u                         Update package database\n");
    printf("  upac help                       Show this help\n");
}

static int check_root(void) {
    if (geteuid() != 0) {
        fprintf(stderr, "[upac] This operation requires root privileges. Use sudo.\n");
        return -1;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        print_usage();
        return 1;
    }

    if (strcmp(argv[1], "help") == 0 || strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0) {
        print_usage();
        return 0;
    }

    if (strcmp(argv[1], "-r") == 0) {
        if (argc < 3) {
            fprintf(stderr, "upac: missing package name\n");
            return 1;
        }
        if (check_root() != 0) return 1;
        return upac_remove(argv[2]) == 0 ? 0 : 1;
    }

    if (strcmp(argv[1], "-U") == 0) {
        if (check_root() != 0) return 1;
        const char *pkg_name = (argc >= 3) ? argv[2] : NULL;
        return upac_update(pkg_name) == 0 ? 0 : 1;
    }

    if (strcmp(argv[1], "-s") == 0) {
        if (argc < 3) {
            fprintf(stderr, "upac: usage: upac -s ogr|local:<query>\n");
            return 1;
        }

        char arg_copy[1024];
        strncpy(arg_copy, argv[2], sizeof(arg_copy) - 1);
        arg_copy[sizeof(arg_copy) - 1] = '\0';

        char *colon = strchr(arg_copy, ':');
        if (!colon) {
            fprintf(stderr, "upac: usage: upac -s ogr|local:<query>\n");
            return 1;
        }

        *colon = '\0';
        char *source = arg_copy;
        char *query = colon + 1;

        if (strcmp(source, "ogr") == 0) {
            return upac_search_repo(query);
        } else if (strcmp(source, "local") == 0) {
            return upac_search_local(query);
        } else {
            fprintf(stderr, "upac: invalid search source '%s'\n", source);
            return 1;
        }
    }

    if (strcmp(argv[1], "-l") == 0) {
        return upac_list();
    }

    if (strcmp(argv[1], "-u") == 0) {
        return upac_update_db();
    }

    if (strncmp(argv[1], "ogr:", 4) == 0) {
        if (check_root() != 0) return 1;
        return upac_install_repo(argv[1] + 4) == 0 ? 0 : 1;
    }

    if (strncmp(argv[1], "local:", 6) == 0) {
        if (check_root() != 0) return 1;
        return upac_install_local(argv[1] + 6) == 0 ? 0 : 1;
    }

    fprintf(stderr, "upac: unknown command '%s'\n", argv[1]);
    print_usage();
    return 1;
}
