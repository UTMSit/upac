#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include "upac.h"

int upac_search_local(const char *query) {
    printf("[upac] Searching local packages for '%s':\n", query);

    DIR *dir = opendir(UPAC_LOCAL_DIR);
    if (!dir) {
        printf("  (no local packages directory)\n");
        return 0;
    }

    struct dirent *entry;
    int found = 0;

    while ((entry = readdir(dir)) != NULL) {
        if (strstr(entry->d_name, ".build") && strstr(entry->d_name, query)) {
            printf("  %s\n", entry->d_name);
            found = 1;
        }
    }

    closedir(dir);

    if (!found) printf("  (no matches)\n");

    return 0;
}
