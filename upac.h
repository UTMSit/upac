#ifndef UPAC_H
#define UPAC_H

#include "config.h"

typedef struct {
    char name[256];
    char version[64];
    int revision;
    char depends[16][256];
    int dep_count;
    char url[512];
    char build_script[4096];
} Package;

typedef struct {
    char name[256];
    char version[64];
    int revision;
    char install_path[512];
} InstalledPackage;

int upac_install_repo(const char *pkg_path);
int upac_install_local(const char *pkg_name);
int upac_remove(const char *pkg_name);
int upac_search_repo(const char *query);
int upac_search_local(const char *query);
int upac_list(void);
int upac_update_db(void);

Package *upac_parse_build_file(const char *path);
void upac_free_package(Package *pkg);
Package *upac_load_repo_package(const char *pkg_path);

int upac_db_init(void);
int upac_db_add(const InstalledPackage *pkg);
int upac_db_remove(const char *name);
int upac_db_find(const char *name, InstalledPackage *result);
int upac_db_list_all(InstalledPackage **list, int *count);
int upac_db_save(void);

int upac_resolve_deps(Package *pkg);
int upac_fetch_source(Package *pkg, const char *dest_dir);
int upac_build_package(Package *pkg, const char *build_dir);
int upac_install_package(Package *pkg, const char *install_dir);

int mkdir_p(const char *path);
int upac_copy_tree(const char *src, const char *dst, FILE *file_list);
int upac_remove_files(const char *pkg_name);

#endif
