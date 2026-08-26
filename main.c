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
    printf("  upac -s ogr|local <query>       Search packages\n");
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
        return upac_remove(argv[2]);
    }

    if (strcmp(argv[1], "-s") == 0) {
        if (argc < 4) {
            fprintf(stderr, "upac: usage: upac -s ogr|local <query>\n");
            return 1;
        }
        if (strcmp(argv[2], "ogr") == 0) {
            return upac_search_repo(argv[3]);
        } else if (strcmp(argv[2], "local") == 0) {
            return upac_search_local(argv[3]);
        } else {
            fprintf(stderr, "upac: invalid search source '%s'\n", argv[2]);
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
        return upac_install_repo(argv[1] + 4);
    }

    if (strncmp(argv[1], "local:", 6) == 0) {
        if (check_root() != 0) return 1;
        return upac_install_local(argv[1] + 6);
    }

    fprintf(stderr, "upac: unknown command '%s'\n", argv[1]);
    print_usage();
    return 1;
}
