sc.true

#import <syscall>
#import <string>
#import <io>
#import <mem>
#import "sysx"
#import "util"
#import "upac"

const LOCK_EX = 2;
const LOCK_UN = 8;

sect.dbstate
    u64 db_ptr = 0;
    i64 db_count = 0;
    i64 db_capacity = 0;
    u64 db_initialized = 0;
EOS

export fn upac_db_entry(i64 idx) -> u64 {
    u64 base = dbstate:db_ptr;
    u64 off = (u64)idx * 840;
    return(base + off);
}

export fn upac_db_name_ptr(i64 idx) -> u8* { u64 a = upac_db_entry(idx); return((u8*)a); }
export fn upac_db_ver_ptr(i64 idx) -> u8* { u64 a = upac_db_entry(idx) + 256; return((u8*)a); }
export fn upac_db_rev_val(i64 idx) -> i64 { u64 a = upac_db_entry(idx) + 320; i64* p = (i64*)a; return(p[0]); }
export fn upac_db_set_rev(i64 idx, i64 v) { u64 a = upac_db_entry(idx) + 320; i64* p = (i64*)a; p[0] = v; }
export fn upac_db_path_ptr(i64 idx) -> u8* { u64 a = upac_db_entry(idx) + 328; return((u8*)a); }

export fn upac_db_lock() -> i64 {
    u8 lock_path[1024];
    upac_copy_string(lock_path*adr, 1024, "/var/lib/upac/installed.db.lock");
    upac_mkdir_p("/var/lib/upac");
    i64 fd = sys_open(lock_path*adr, 66, 420);
    if (syscall_error((u64)fd) == 1) { return(0 - 1); }
    u64 r = sys_flock((u64)fd, LOCK_EX);
    if (syscall_error(r) == 1) { sys_close((u64)fd); return(0 - 1); }
    return(fd);
}

export fn upac_db_unlock(i64 fd) {
    if (fd >= 0) { sys_flock((u64)fd, LOCK_UN); sys_close((u64)fd); }
}

export fn upac_db_ensure_cap() -> i64 {
    if (dbstate:db_count < dbstate:db_capacity) { return(0); }
    i64 new_cap = dbstate:db_capacity * 2;
    if (new_cap < 64) { new_cap = 64; }
    u8* new_ptr = malloc((u64)new_cap * 840);
    if (new_ptr == null) { return(0 - 1); }
    u64 i = 0;
    u64 total = (u64)dbstate:db_count * 840;
    u8* oldp = (u8*)dbstate:db_ptr;
    while (i < total) { new_ptr[i] = oldp[i]; i = i + 1; }
    dbstate:db_ptr = (u64)new_ptr;
    dbstate:db_capacity = new_cap;
    return(0);
}

export fn upac_db_save() -> i64 {
    u8 tmp_path[1024];
    upac_copy_string(tmp_path*adr, 1024, "/var/lib/upac/installed.db.tmp");
    upac_mkdir_p("/var/lib/upac");
    i64 fd = sys_open(tmp_path*adr, 577, 420);
    if (syscall_error((u64)fd) == 1) { print_string("[upac] cannot write database\n"); return(0 - 1); }

    i64 i = 0;
    while (i < dbstate:db_count) {
        u8 line[1024];
        u64 pos = 0;
        u8* name = upac_db_name_ptr(i);
        u8* ver = upac_db_ver_ptr(i);
        u8* path = upac_db_path_ptr(i);
        i64 rev = upac_db_rev_val(i);

        u64 j = 0;
        while (name[j] != 0 && pos < 1000) { line[pos] = name[j]; pos = pos + 1; j = j + 1; }
        line[pos] = 32; pos = pos + 1;
        j = 0;
        while (ver[j] != 0 && pos < 1000) { line[pos] = ver[j]; pos = pos + 1; j = j + 1; }
        line[pos] = 32; pos = pos + 1;

        u8 revbuf[32];
        u8* rb = itoa(rev, revbuf*adr);
        j = 0;
        while (rb[j] != 0 && pos < 1000) { line[pos] = rb[j]; pos = pos + 1; j = j + 1; }
        line[pos] = 32; pos = pos + 1;

        j = 0;
        while (path[j] != 0 && pos < 1020) { line[pos] = path[j]; pos = pos + 1; j = j + 1; }
        line[pos] = 10; pos = pos + 1;
        line[pos] = 0;

        u64 wr = sys_write((u64)fd, line*adr, pos);
        if (syscall_error(wr) == 1) { sys_close((u64)fd); return(0 - 1); }
        i = i + 1;
    }

    sys_fsync((u64)fd);
    sys_close((u64)fd);
    u64 rr = sys_rename(tmp_path*adr, "/var/lib/upac/installed.db");
    if (syscall_error(rr) == 1) { return(0 - 1); }
    return(0);
}

export fn upac_db_parse_line(u8* line, InstalledPackage* pkg) -> i64 {
    u8 name[256];
    u8 ver[64];
    u8 revbuf[32];
    u8 path[512];
    upac_zero(name*adr, 256);
    upac_zero(ver*adr, 64);
    upac_zero(revbuf*adr, 32);
    upac_zero(path*adr, 512);

    u64 i = 0;
    u64 field = 0;
    u64 fields = 0;
    u64 pos = 0;
    while (1) {
        u8 c = line[i];
        if (c == 32 || c == 9 || c == 10 || c == 13 || c == 0) {
            if (field == 0) { name[pos] = 0; }
            if (field == 1) { ver[pos] = 0; }
            if (field == 2) { revbuf[pos] = 0; }
            if (field == 3) { path[pos] = 0; }
            fields = fields + 1;
            if (c == 0 || c == 10 || c == 13) { break; }
            while (line[i] == 32 || line[i] == 9) { i = i + 1; }
            field = field + 1;
            pos = 0;
            if (field > 3) { break; }
            continue;
        }
        if (field == 0 && pos < 255) { name[pos] = c; pos = pos + 1; }
        if (field == 1 && pos < 63) { ver[pos] = c; pos = pos + 1; }
        if (field == 2 && pos < 31) { revbuf[pos] = c; pos = pos + 1; }
        if (field == 3 && pos < 511) { path[pos] = c; pos = pos + 1; }
        i = i + 1;
    }

    // Require at least name/version/revision and a numeric revision so
    // truncated or corrupt DB lines are ignored instead of becoming fake
    // "0-revision" packages.
    if (fields < 3 || name[0] == 0 || revbuf[0] == 0) { return(0 - 1); }
    u64 ri = 0;
    while (revbuf[ri] != 0) {
        if (revbuf[ri] < 48 || revbuf[ri] > 57) { return(0 - 1); }
        ri = ri + 1;
    }
    upac_copy_string(pkg->name*adr, 256, name*adr);
    upac_copy_string(pkg->ver*adr, 64, ver*adr);
    pkg->revision = (i64)atoi(revbuf*adr);
    if (path[0] == 0) { upac_copy_string(pkg->install_path*adr, 512, "/"); }
    else { upac_copy_string(pkg->install_path*adr, 512, path*adr); }
    return(0);
}

export fn upac_db_init() -> i64 {
    if (dbstate:db_initialized == 1) { return(0); }
    dbstate:db_count = 0;
    dbstate:db_capacity = 64;
    dbstate:db_ptr = (u64)malloc((u64)dbstate:db_capacity * 840);
    if (dbstate:db_ptr == 0) { print_string("[upac] db alloc failed\n"); return(0 - 1); }

    i64 fd = sys_open("/var/lib/upac/installed.db", 0, 0);
    if (syscall_error((u64)fd) == 1) {
        upac_mkdir_p("/var/lib/upac");
        i64 fd2 = sys_open("/var/lib/upac/installed.db", 577, 420);
        if (syscall_error((u64)fd2) == 0) { sys_close((u64)fd2); }
        dbstate:db_initialized = 1;
        return(0);
    }

    u8 buf[4096];
    u8 line[1024];
    u64 line_pos = 0;
    i64 running = 1;
    while (running == 1) {
        i64 n = sys_read((u64)fd, buf*adr, 4096);
        if (n <= 0) { running = 0; }
        else {
            u64 bi = 0;
            while (bi < (u64)n) {
                u8 c = buf[bi];
                if (c == 10 || line_pos >= 1022) {
                    line[line_pos] = 0;
                    if (upac_db_ensure_cap() == 0) {
                        InstalledPackage tmp;
                        if (upac_db_parse_line(line*adr, tmp*adr) == 0) {
                            upac_copy_string(upac_db_name_ptr(dbstate:db_count), 256, tmp.name*adr);
                            upac_copy_string(upac_db_ver_ptr(dbstate:db_count), 64, tmp.ver*adr);
                            upac_db_set_rev(dbstate:db_count, tmp.revision);
                            upac_copy_string(upac_db_path_ptr(dbstate:db_count), 512, tmp.install_path*adr);
                            dbstate:db_count = dbstate:db_count + 1;
                        }
                    }
                    line_pos = 0;
                } else {
                    if (c != 13) { line[line_pos] = c; line_pos = line_pos + 1; }
                }
                bi = bi + 1;
            }
        }
    }
    if (line_pos > 0) {
        line[line_pos] = 0;
        if (upac_db_ensure_cap() == 0) {
            InstalledPackage tmp2;
            if (upac_db_parse_line(line*adr, tmp2*adr) == 0) {
                upac_copy_string(upac_db_name_ptr(dbstate:db_count), 256, tmp2.name*adr);
                upac_copy_string(upac_db_ver_ptr(dbstate:db_count), 64, tmp2.ver*adr);
                upac_db_set_rev(dbstate:db_count, tmp2.revision);
                upac_copy_string(upac_db_path_ptr(dbstate:db_count), 512, tmp2.install_path*adr);
                dbstate:db_count = dbstate:db_count + 1;
            }
        }
    }
    sys_close((u64)fd);
    dbstate:db_initialized = 1;
    return(0);
}

export fn upac_db_add(InstalledPackage* pkg) -> i64 {
    i64 i = 0;
    while (i < dbstate:db_count) {
        if (strcmp(upac_db_name_ptr(i), pkg->name*adr) == 0) {
            upac_copy_string(upac_db_name_ptr(i), 256, pkg->name*adr);
            upac_copy_string(upac_db_ver_ptr(i), 64, pkg->ver*adr);
            upac_db_set_rev(i, pkg->revision);
            upac_copy_string(upac_db_path_ptr(i), 512, pkg->install_path*adr);
            return(upac_db_save());
        }
        i = i + 1;
    }
    if (upac_db_ensure_cap() != 0) { print_string("[upac] database full\n"); return(0 - 1); }
    upac_copy_string(upac_db_name_ptr(dbstate:db_count), 256, pkg->name*adr);
    upac_copy_string(upac_db_ver_ptr(dbstate:db_count), 64, pkg->ver*adr);
    upac_db_set_rev(dbstate:db_count, pkg->revision);
    upac_copy_string(upac_db_path_ptr(dbstate:db_count), 512, pkg->install_path*adr);
    dbstate:db_count = dbstate:db_count + 1;
    return(upac_db_save());
}

export fn upac_db_remove(u8* name) -> i64 {
    i64 i = 0;
    while (i < dbstate:db_count) {
        if (strcmp(upac_db_name_ptr(i), name) == 0) {
            i64 j = i;
            while (j + 1 < dbstate:db_count) {
                upac_copy_string(upac_db_name_ptr(j), 256, upac_db_name_ptr(j + 1));
                upac_copy_string(upac_db_ver_ptr(j), 64, upac_db_ver_ptr(j + 1));
                upac_db_set_rev(j, upac_db_rev_val(j + 1));
                upac_copy_string(upac_db_path_ptr(j), 512, upac_db_path_ptr(j + 1));
                j = j + 1;
            }
            dbstate:db_count = dbstate:db_count - 1;
            return(upac_db_save());
        }
        i = i + 1;
    }
    return(0 - 1);
}

export fn upac_db_find(u8* name, InstalledPackage* result) -> i64 {
    i64 i = 0;
    while (i < dbstate:db_count) {
        if (strcmp(upac_db_name_ptr(i), name) == 0) {
            if (result != null) {
                upac_copy_string(result->name*adr, 256, upac_db_name_ptr(i));
                upac_copy_string(result->ver*adr, 64, upac_db_ver_ptr(i));
                result->revision = upac_db_rev_val(i);
                upac_copy_string(result->install_path*adr, 512, upac_db_path_ptr(i));
            }
            return(0);
        }
        i = i + 1;
    }
    return(0 - 1);
}

export fn upac_db_count() -> i64 { return(dbstate:db_count); }

export fn upac_db_get(i64 idx, InstalledPackage* result) -> i64 {
    if (idx < 0 || idx >= dbstate:db_count) { return(0 - 1); }
    if (result != null) {
        upac_copy_string(result->name*adr, 256, upac_db_name_ptr(idx));
        upac_copy_string(result->ver*adr, 64, upac_db_ver_ptr(idx));
        result->revision = upac_db_rev_val(idx);
        upac_copy_string(result->install_path*adr, 512, upac_db_path_ptr(idx));
    }
    return(0);
}

export fn upac_db_list_all(InstalledPackage* list, i64 max_count) -> i64 {
    i64 n = dbstate:db_count;
    if (n > max_count) { n = max_count; }
    i64 i = 0;
    while (i < n) {
        upac_copy_string(list[i].name*adr, 256, upac_db_name_ptr(i));
        upac_copy_string(list[i].ver*adr, 64, upac_db_ver_ptr(i));
        list[i].revision = upac_db_rev_val(i);
        upac_copy_string(list[i].install_path*adr, 512, upac_db_path_ptr(i));
        i = i + 1;
    }
    return(n);
}
