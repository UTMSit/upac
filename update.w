sc.true

#import <syscall>
#import <string>
#import <io>
#import <unistd>
#import <mem>
#import "util"
#import "upac"
#import "build"
#import "db"
#import "repo"
#import "install"

export fn upac_try_find_repo_pkg(u8* name, u8* repo_path, u64 repo_path_size) -> i64 {
    if (upac_file_exists("/var/cache/upac/repo") == 0) {
        if (upac_update_db() != 0) { return(0 - 1); }
    }

    DIR* repo_dir = opendir("/var/cache/upac/repo");
    if (repo_dir == null) { return(0 - 1); }

    u8* cat_entry = readdir(repo_dir);
    while (cat_entry != null) {
        if (cat_entry[0] != 46) {
            u8 cat_path[1024];
            upac_path_join2(cat_path*adr, 1024, "/var/cache/upac/repo", cat_entry);
            if (upac_is_dir(cat_path*adr) == 1) {
                u8 build_file[1024];
                upac_path_join3(build_file*adr, 1024, "/var/cache/upac/repo", cat_entry, name);
                u64 bl = strlen(build_file*adr);
                if (bl + 6 < 1024) {
                    build_file[bl] = 46; build_file[bl+1] = 98; build_file[bl+2] = 117; build_file[bl+3] = 105; build_file[bl+4] = 108; build_file[bl+5] = 100; build_file[bl+6] = 0;
                }
                if (upac_file_exists(build_file*adr) == 1) {
                    upac_path_join2(repo_path, repo_path_size, cat_entry, name);
                    closedir(repo_dir);
                    return(0);
                }
            }
        }
        cat_entry = readdir(repo_dir);
    }

    closedir(repo_dir);
    return(0 - 1);
}

export fn upac_update_single(u8* name) -> i64 {
    upac_db_init();

    InstalledPackage installed;
    if (upac_db_find(name, installed*adr) != 0) {
        print_string("[upac] Package '");
        print_string(name);
        print_string("' is not installed\n");
        return(0 - 1);
    }

    u8 repo_path[512];
    if (upac_try_find_repo_pkg(name, repo_path*adr, 512) != 0) {
        print_string("[upac] Package '");
        print_string(name);
        print_string("' not found in repository\n");
        return(0 - 1);
    }

    Package* pkg = upac_pkg_scratch();
    if (upac_load_repo_package(repo_path*adr, pkg) != 0) { return(0 - 1); }

    if (pkg->ver[0] == 0) {
        print_string("[upac] Cannot determine repo version for ");
        print_string(name);
        print_char(10);
        return(0 - 1);
    }

    i64 vcmp = compare_versions(pkg->ver*adr, installed.ver*adr);
    if (vcmp < 0 || (vcmp == 0 && installed.revision >= pkg->revision)) {
        print_string("[upac] ");
        print_string(name);
        print_char(45);
        print_string(installed.ver*adr);
        print_string("-r");
        upac_print_u64((u64)installed.revision);
        print_string(" is already up to date\n");
        return(0);
    }

    print_string("[upac] Updating ");
    print_string(name);
    print_string(": ");
    print_string(installed.ver*adr);
    print_string("-r");
    upac_print_u64((u64)installed.revision);
    print_string(" -> ");
    print_string(pkg->ver*adr);
    print_string("-r");
    upac_print_u64((u64)pkg->revision);
    print_char(10);

    u8* install_dir = "/";
    if (installed.install_path[0] != 0) { install_dir = installed.install_path*adr; }
    return(upac_install_package(pkg, install_dir));
}

export fn upac_update(u8* pkg_name) -> i64 {
    if (pkg_name != null) {
        return(upac_update_single(pkg_name));
    }

    upac_db_init();

    i64 count = upac_db_count();
    if (count <= 0) {
        print_string("[upac] No packages installed\n");
        return(0);
    }

    i64 updated = 0;
    i64 failed = 0;
    i64 up_to_date = 0;

    i64 i = 0;
    while (i < count) {
        InstalledPackage cur;
        if (upac_db_get(i, cur*adr) != 0) {
            failed = failed + 1;
            i = i + 1;
            continue;
        }

        u8 repo_path[512];
        if (upac_try_find_repo_pkg(cur.name*adr, repo_path*adr, 512) != 0) {
            up_to_date = up_to_date + 1;
            i = i + 1;
            continue;
        }

        Package* apkg = upac_pkg_scratch();
        if (upac_load_repo_package(repo_path*adr, apkg) != 0) {
            failed = failed + 1;
            i = i + 1;
            continue;
        }

        i64 need_update = 0;
        if (apkg->ver[0] != 0) {
            i64 cmp = compare_versions(apkg->ver*adr, cur.ver*adr);
            if (cmp > 0) { need_update = 1; }
            if (cmp == 0 && apkg->revision > cur.revision) { need_update = 1; }
        }

        if (need_update == 0) {
            up_to_date = up_to_date + 1;
            i = i + 1;
            continue;
        }

        print_string("[upac] Updating ");
        print_string(cur.name*adr);
        print_string(": ");
        print_string(cur.ver*adr);
        print_string("-r");
        upac_print_u64((u64)cur.revision);
        print_string(" -> ");
        print_string(apkg->ver*adr);
        print_string("-r");
        upac_print_u64((u64)apkg->revision);
        print_char(10);

        u8* install_dir = "/";
        if (cur.install_path[0] != 0) { install_dir = cur.install_path*adr; }
        if (upac_install_package(apkg, install_dir) == 0) {
            updated = updated + 1;
        } else {
            print_string("[upac] Failed to update ");
            print_string(cur.name*adr);
            print_char(10);
            failed = failed + 1;
        }

        i = i + 1;
    }

    print_string("[upac] Update complete: ");
    upac_print_u64((u64)updated);
    print_string(" updated, ");
    upac_print_u64((u64)up_to_date);
    print_string(" up to date, ");
    upac_print_u64((u64)failed);
    print_string(" failed\n");

    if (failed > 0) { return(0 - 1); }
    return(0);
}
