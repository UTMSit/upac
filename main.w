sc.true

#import <io>
#import <syscall>
#import <string>
#import <args>
#import <mem>
#import <process>
#import "util"
#import "db"
#import "repo"
#import "install"
#import "remove"
#import "search"
#import "update"
#import "net"

fn print_usage() {
    print_string("upac 1.0-wand - comrun7 package manager\n\n");
    print_string("Usage:\n");
    print_string("  upac ogr:<category>/<package>   Install from official repo\n");
    print_string("  upac -b ogr:<category>/<package>  Install prebuilt binary if available\n");
    print_string("  upac --binary ogr:<...>         Same as -b (falls back to source build)\n");
    print_string("  upac --no-dependencies ogr:<...>  Install package without dependencies\n");
    print_string("  upac -ndp ogr:<...>             Same as --no-dependencies\n");
    print_string("  upac local:<package>            Install from local build file\n");
    print_string("  upac -r <package>               Remove package\n");
    print_string("  upac -U [package]               Update all or specific package\n");
    print_string("  upac -s ogr:<query>             Search official repo (fuzzy)\n");
    print_string("  upac -s local:<query>           Search local packages\n");
    print_string("  upac -l                         List installed packages\n");
    print_string("  upac -u                         Update package database\n");
    print_string("  upac help                       Show this help\n");
}

fn check_root() -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] This operation requires root privileges. Use sudo.\n");
        return(0 - 1);
    }
    return(0);
}

fn main(u64 argc, u64 argv, u64 envp) -> u64 {
    mem_init(33554432);
    process_set_envp(envp);
    if (argc < 2) {
        print_usage();
        return(1);
    }

    // Scan for -b/--binary and --no-dependencies/-ndp (must precede
    // the command/package) and locate the remaining command argument.
    i64 binary_flag = 0;
    i64 nodeps_flag = 0;
    u64 spec_idx = 0;
    u64 scan_i = 1;
    while (scan_i < argc) {
        u8* a = get_arg(argv, scan_i);
        if (strcmp(a, "-b") == 0 || strcmp(a, "--binary") == 0) {
            binary_flag = 1;
        } else if (strcmp(a, "--no-dependencies") == 0 || strcmp(a, "-ndp") == 0) {
            nodeps_flag = 1;
        } else if (spec_idx == 0) {
            spec_idx = scan_i;
        }
        scan_i = scan_i + 1;
    }
    if (nodeps_flag == 1) { upac_set_no_deps(1); }
    if (spec_idx == 0) {
        print_usage();
        return(1);
    }
    if (binary_flag == 1) {
        upac_set_binary_mode(1);
        u8* bin_url = getenv(envp, "UPAC_BIN_URL");
        if (bin_url != null) { upac_set_bin_url(bin_url); }
    }
    u64 name_idx = spec_idx + 1;

    u8* arg1 = get_arg(argv, spec_idx);

    if (strcmp(arg1, "help") == 0 || strcmp(arg1, "-h") == 0 || strcmp(arg1, "--help") == 0) {
        print_usage();
        return(0);
    }

    if (strcmp(arg1, "-r") == 0) {
        if (name_idx >= argc) {
            print_string("upac: missing package name\n");
            return(1);
        }
        if (check_root() != 0) { return(1); }
        u8* name = get_arg(argv, name_idx);
        if (upac_remove(name) == 0) { return(0); }
        return(1);
    }

    if (strcmp(arg1, "-U") == 0) {
        if (check_root() != 0) { return(1); }
        u8* name = null;
        if (name_idx < argc) { name = get_arg(argv, name_idx); }
        if (upac_update(name) == 0) { return(0); }
        return(1);
    }

    if (strcmp(arg1, "-s") == 0) {
        if (name_idx >= argc) {
            print_string("upac: usage: upac -s ogr|local:<query>\n");
            return(1);
        }
        u8* arg2 = get_arg(argv, name_idx);
        u8 source[16];
        u8 query[256];
        source[0] = 0;
        query[0] = 0;
        u64 i = 0;
        u64 colon = 99999;
        while (arg2[i] != 0) {
            if (arg2[i] == 58 && colon == 99999) { colon = i; }
            i = i + 1;
        }
        if (colon == 99999) {
            print_string("upac: usage: upac -s ogr|local:<query>\n");
            return(1);
        }
        u64 si = 0;
        while (si < colon && si < 15) { source[si] = arg2[si]; si = si + 1; }
        source[si] = 0;
        u64 qi = 0;
        u64 j = colon + 1;
        while (arg2[j] != 0 && qi < 255) { query[qi] = arg2[j]; qi = qi + 1; j = j + 1; }
        query[qi] = 0;

        if (strcmp(source*adr, "ogr") == 0) {
            return((u64)upac_search_repo(query*adr));
        }
        if (strcmp(source*adr, "local") == 0) {
            return((u64)upac_search_local(query*adr));
        }
        print_string("upac: invalid search source\n");
        return(1);
    }

    if (strcmp(arg1, "-l") == 0) {
        if (upac_list() == 0) { return(0); }
        return(1);
    }

    if (strcmp(arg1, "-u") == 0) {
        if (upac_update_db() != 0) { return(1); }
        if (binary_flag == 1) {
            if (upac_update_db_bin() != 0) { return(1); }
        }
        return(0);
    }

    if (upac_starts_with(arg1, "ogr:") == 1) {
        if (check_root() != 0) { return(1); }
        if (upac_install_repo(arg1 + 4) == 0) { return(0); }
        return(1);
    }

    if (upac_starts_with(arg1, "local:") == 1) {
        if (check_root() != 0) { return(1); }
        if (upac_install_local(arg1 + 6) == 0) { return(0); }
        return(1);
    }

    print_string("upac: unknown command '");
    print_string(arg1);
    print_string("'\n");
    print_usage();
    return(1);
}
