sc.true

#import <syscall>
#import <string>
#import <mem>
#import <io>
#import <process>

export fn upac_zero(u8* p, u64 n) {
    u64 i = 0;
    while (i < n) { p[i] = 0; i = i + 1; }
}

export fn upac_copy_string(u8* dst, u64 dst_size, u8* src) {
    if (dst_size == 0) { return; }
    if (src == null) { dst[0] = 0; return; }
    u64 i = 0;
    u64 limit = dst_size - 1;
    while (i < limit) {
        u8 c = src[i];
        if (c == 0) { break; }
        dst[i] = c;
        i = i + 1;
    }
    dst[i] = 0;
}

export fn upac_streq(u8* a, u8* b) -> i64 {
    if (strcmp(a, b) == 0) {
        return(1);
    }
    return(0);
}

export fn upac_starts_with(u8* s, u8* prefix) -> i64 {
    u64 i = 0;
    while (1) {
        u8 pc = prefix[i];
        if (pc == 0) {
            return(1);
        }
        u8 sc = s[i];
        if (sc != pc) {
            return(0);
        }
        i = i + 1;
    }
    return(0);
}

export fn upac_contains(u8* haystack, u8* needle) -> i64 {
    if (haystack == null || needle == null) { return(0); }
    if (needle[0] == 0) { return(1); }
    u64 nlen = strlen(needle);
    u64 hlen = strlen(haystack);
    if (nlen > hlen) { return(0); }
    u64 i = 0;
    while (i + nlen <= hlen) {
        u64 j = 0;
        u64 ok = 1;
        while (j < nlen) {
            if (haystack[i + j] != needle[j]) { ok = 0; j = nlen; }
            else { j = j + 1; }
        }
        if (ok == 1) { return(1); }
        i = i + 1;
    }
    return(0);
}

export fn upac_trim(u8* s) -> u8* {
    u8* p = s;
    while (p[0] == 32 || p[0] == 9 || p[0] == 10 || p[0] == 13) {
        p = p + 1;
    }
    u64 len = strlen(p);
    while (len > 0) {
        u8 c = p[len - 1];
        if (c == 32 || c == 9 || c == 10 || c == 13) {
            p[len - 1] = 0;
            len = len - 1;
        } else {
            len = 0;
        }
    }
    return(p);
}

export fn upac_strip_quotes(u8* s) -> u8* {
    u8* p = s;
    while (p[0] == 34 || p[0] == 39) {
        p = p + 1;
    }
    u64 len = strlen(p);
    while (len > 0) {
        u8 c = p[len - 1];
        if (c == 34 || c == 39) {
            p[len - 1] = 0;
            len = len - 1;
        } else {
            len = 0;
        }
    }
    return(p);
}

export fn upac_is_space(u8 c) -> i64 {
    if (c == 32 || c == 9 || c == 10 || c == 13) {
        return(1);
    }
    return(0);
}

export fn upac_is_alnum(u8 c) -> i64 {
    if (c >= 48 && c <= 57) { return(1); }
    if (c >= 65 && c <= 90) { return(1); }
    if (c >= 97 && c <= 122) { return(1); }
    return(0);
}

export fn is_valid_pkg_name(u8* name) -> i64 {
    if (name == null) { return(0); }
    if (name[0] == 0) { return(0); }
    u64 i = 0;
    while (name[i] != 0) {
        u8 c = name[i];
        if (upac_is_alnum(c) == 0 && c != 45 && c != 95) {
            return(0);
        }
        i = i + 1;
    }
    return(1);
}

export fn upac_file_exists(u8* path) -> i64 {
    u8* st = malloc(144);
    if (st == null) { return(0); }
    u64 ret = sys_stat(path, st);
    i64 ok = 1;
    if (syscall_error(ret) == 1) { ok = 0; }
    mfree(st);
    return(ok);
}

export fn upac_is_dir(u8* path) -> i64 {
    u8 statbuf[144];
    u64 ret = sys_stat(path, statbuf*adr);
    if (syscall_error(ret) == 1) {
        return(0);
    }
    u32* mode_ptr = statbuf*adr + 24;
    u32 mode = mode_ptr[0];
    if ((mode & 61440) == 16384) {
        return(1);
    }
    return(0);
}

export fn upac_mkdir_p(u8* path) -> i64 {
    u8 tmp[1024];
    upac_copy_string(tmp*adr, 1024, path);
    u64 len = strlen(tmp*adr);
    if (len == 0) { return(0 - 1); }
    if (tmp[len - 1] == 47) {
        tmp[len - 1] = 0;
        len = len - 1;
    }
    u64 i = 1;
    while (i <= len) {
        if (tmp[i] == 47 || tmp[i] == 0) {
            u8 old = tmp[i];
            tmp[i] = 0;
            if (upac_file_exists(tmp*adr) == 0) {
                u64 r = sys_mkdir(tmp*adr, 493);
                if (syscall_error(r) == 1) {
                    if (upac_is_dir(tmp*adr) == 0) {
                        return(0 - 1);
                    }
                }
            }
            tmp[i] = old;
        }
        i = i + 1;
    }
    return(0);
}

export fn upac_path_join2(u8* dst, u64 dst_size, u8* a, u8* b) {
    upac_copy_string(dst, dst_size, a);
    u64 len = strlen(dst);
    if (len > 0 && dst[len - 1] != 47) {
        if (len + 1 < dst_size) {
            dst[len] = 47;
            dst[len + 1] = 0;
            len = len + 1;
        }
    }
    u64 i = 0;
    while (b[i] != 0 && len + 1 < dst_size) {
        dst[len] = b[i];
        len = len + 1;
        i = i + 1;
    }
    dst[len] = 0;
}

export fn upac_path_join3(u8* dst, u64 dst_size, u8* a, u8* b, u8* c) {
    u8 tmp[1024];
    upac_path_join2(tmp*adr, 1024, a, b);
    upac_path_join2(dst, dst_size, tmp*adr, c);
}

export fn upac_ends_with(u8* s, u8* suffix) -> i64 {
    u64 sl = strlen(s);
    u64 sufl = strlen(suffix);
    if (sufl > sl) { return(0); }
    u64 start = sl - sufl;
    u64 i = 0;
    while (i < sufl) {
        if (s[start + i] != suffix[i]) {
            return(0);
        }
        i = i + 1;
    }
    return(1);
}

export fn upac_last_char(u8* s) -> u8 {
    u64 len = strlen(s);
    if (len == 0) { return(0); }
    return(s[len - 1]);
}

export fn upac_write_file(u8* path, u8* content) -> i64 {
    i64 fd = sys_open(path, 577, 420);
    if (syscall_error((u64)fd) == 1) {
        return(0 - 1);
    }
    u64 len = strlen(content);
    if (len > 0) {
        u64 wr = sys_write((u64)fd, content, len);
        if (syscall_error(wr) == 1) {
            sys_close((u64)fd);
            return(0 - 1);
        }
    }
    sys_close((u64)fd);
    return(0);
}

export fn upac_append_file(u8* path, u8* content) -> i64 {
    i64 fd = sys_open(path, 1089, 420);
    if (syscall_error((u64)fd) == 1) {
        return(0 - 1);
    }
    u64 len = strlen(content);
    if (len > 0) {
        u64 wr = sys_write((u64)fd, content, len);
        if (syscall_error(wr) == 1) {
            sys_close((u64)fd);
            return(0 - 1);
        }
    }
    sys_close((u64)fd);
    return(0);
}

export fn upac_run_cmd(u8* cmd) -> i64 {
    print_string("[upac] Running: ");
    print_string(cmd);
    print_char(10);
    i64 ret = process_exec_shell_wait(cmd);
    if (ret == 0) {
        return(0);
    }
    return(0 - 1);
}

export fn upac_print_u64(u64 n) {
    u8 buf[32];
    u8* s = itoa((i64)n, buf*adr);
    print_string(s);
}

export fn upac_print_i64(i64 n) {
    u8 buf[32];
    u8* s = itoa(n, buf*adr);
    print_string(s);
}

export fn upac_remove_path(u8* path) -> i64 {
    if (upac_is_dir(path) == 1) {
        u8 cmd[2048];
        upac_copy_string(cmd*adr, 2048, "rm -rf '");
        u64 len = strlen(cmd*adr);
        u64 i = 0;
        while (path[i] != 0 && len + 2 < 2048) {
            cmd[len] = path[i];
            len = len + 1;
            i = i + 1;
        }
        cmd[len] = 39;
        cmd[len + 1] = 0;
        return(upac_run_cmd(cmd*adr));
    }
    u64 r = sys_unlink(path);
    if (syscall_error(r) == 1) {
        return(0 - 1);
    }
    return(0);
}
