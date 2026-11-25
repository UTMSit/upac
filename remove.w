sc.true

#import <syscall>
#import <string>
#import <io>
#import "sysx"
#import "util"
#import "upac"
#import "db"

export fn upac_remove(u8* pkg_name) -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] Must be run as root to remove packages\n");
        return(0 - 1);
    }

    upac_db_init();

    InstalledPackage pkg;
    if (upac_db_find(pkg_name, pkg*adr) != 0) {
        print_string("[upac] Package '");
        print_string(pkg_name);
        print_string("' is not installed\n");
        return(0 - 1);
    }

    print_string("[upac] Removing ");
    print_string(pkg.name*adr);
    print_char(45);
    print_string(pkg.ver*adr);
    print_string("-r");
    upac_print_u64((u64)pkg.revision);
    print_char(10);

    u8 files_list_path[1024];
    upac_path_join2(files_list_path*adr, 1024, "/var/lib/upac/files", pkg_name);

    i64 fd = sys_open(files_list_path*adr, 0, 0);
    if (syscall_error((u64)fd) == 1) {
        print_string("[upac] No file list found for ");
        print_string(pkg_name);
        print_char(10);
        upac_db_remove(pkg_name);
        print_string("[upac] Removed from database\n");
        return(0);
    }

    u8 buf[4096];
    u8 line[1024];
    u64 line_pos = 0;
    i64 files_removed = 0;
    i64 running = 1;
    while (running == 1) {
        i64 n = sys_read((u64)fd, buf*adr, 4096);
        if (n <= 0) { running = 0; }
        else {
            u64 bi = 0;
            while (bi < (u64)n) {
                u8 c = buf[bi];
                if (c == 10) {
                    line[line_pos] = 0;
                    if (line[0] != 0) {
                        u8 st[144];
                        u64 lr = upac_sys_lstat(line*adr, st*adr);
                        if (syscall_error(lr) == 0) {
                            u32* mode_ptr = st*adr + 24;
                            u32 mode = mode_ptr[0];
                            u64 is_reg = 0;
                            u64 is_lnk = 0;
                            if ((mode & 61440) == 32768) { is_reg = 1; }
                            if ((mode & 61440) == 40960) { is_lnk = 1; }
                            if (is_reg == 1 || is_lnk == 1) {
                                u64 ur = sys_unlink(line*adr);
                                if (syscall_error(ur) == 0) {
                                    files_removed = files_removed + 1;
                                }
                            }
                        }
                    }
                    line_pos = 0;
                } else {
                    if (c != 13 && line_pos < 1022) {
                        line[line_pos] = c;
                        line_pos = line_pos + 1;
                    }
                }
                bi = bi + 1;
            }
        }
    }
    if (line_pos > 0) {
        line[line_pos] = 0;
        if (line[0] != 0) {
            u8 st[144];
            u64 lr = upac_sys_lstat(line*adr, st*adr);
            if (syscall_error(lr) == 0) {
                u32* mode_ptr = st*adr + 24;
                u32 mode = mode_ptr[0];
                if ((mode & 61440) == 32768 || (mode & 61440) == 40960) {
                    if (syscall_error(sys_unlink(line*adr)) == 0) { files_removed = files_removed + 1; }
                }
            }
        }
    }
    sys_close((u64)fd);

    sys_unlink(files_list_path*adr);
    upac_db_remove(pkg_name);

    print_string("[upac] Removed ");
    print_string(pkg_name);
    print_string(" (");
    upac_print_u64((u64)files_removed);
    print_string(" files)\n");
    return(0);
}
