sc.true

#import <syscall>
#import <mem>
#import <string>
#import <io>
#import <process>
#import "sysx"
#import "util"
#import "upac"

sect.pkgscratch
    u8 buf0[10240];
    u8 buf1[10240];
    u8 buf2[10240];
    u8 buf3[10240];
    u8 buf4[10240];
    u8 buf5[10240];
    u8 buf6[10240];
    u8 buf7[10240];
    u8 buf8[10240];
    u8 buf9[10240];
    u8 buf10[10240];
    u8 buf11[10240];
    u8 buf12[10240];
    u8 buf13[10240];
    u8 buf14[10240];
    u8 buf15[10240];
    i64 idx = 0;
EOS

export fn upac_pkg_scratch() -> u8* {
    i64 i = pkgscratch:idx;
    pkgscratch:idx = pkgscratch:idx + 1;
    if (pkgscratch:idx >= 16) { pkgscratch:idx = 0; }
    u8* p = pkgscratch:buf0*adr;
    if (i == 0) { p = pkgscratch:buf0*adr; }
    if (i == 1) { p = pkgscratch:buf1*adr; }
    if (i == 2) { p = pkgscratch:buf2*adr; }
    if (i == 3) { p = pkgscratch:buf3*adr; }
    if (i == 4) { p = pkgscratch:buf4*adr; }
    if (i == 5) { p = pkgscratch:buf5*adr; }
    if (i == 6) { p = pkgscratch:buf6*adr; }
    if (i == 7) { p = pkgscratch:buf7*adr; }
    if (i == 8) { p = pkgscratch:buf8*adr; }
    if (i == 9) { p = pkgscratch:buf9*adr; }
    if (i == 10) { p = pkgscratch:buf10*adr; }
    if (i == 11) { p = pkgscratch:buf11*adr; }
    if (i == 12) { p = pkgscratch:buf12*adr; }
    if (i == 13) { p = pkgscratch:buf13*adr; }
    if (i == 14) { p = pkgscratch:buf14*adr; }
    if (i == 15) { p = pkgscratch:buf15*adr; }
    u64 j = 0;
    while (j < 10240) { p[j] = 0; j = j + 1; }
    return(p);
}

export fn upac_pkg_alloc() -> u8* {
    u8* p = malloc(10240);
    if (p == null) { return(null); }
    u64 j = 0;
    while (j < 10240) { p[j] = 0; j = j + 1; }
    return(p);
}

export fn upac_pkg_free(u8* p) {
    if (p != null) { mfree(p); }
}

export fn compare_versions(u8* v1, u8* v2) -> i64 {
    u64 i1 = 0;
    u64 i2 = 0;
    while (1) {
        u64 n1 = 0;
        u64 n2 = 0;
        while (v1[i1] != 0 && v1[i1] != 46) {
            if (v1[i1] >= 48 && v1[i1] <= 57) {
                n1 = n1 * 10 + (u64)(v1[i1] - 48);
            }
            i1 = i1 + 1;
        }
        while (v2[i2] != 0 && v2[i2] != 46) {
            if (v2[i2] >= 48 && v2[i2] <= 57) {
                n2 = n2 * 10 + (u64)(v2[i2] - 48);
            }
            i2 = i2 + 1;
        }
        if (n1 < n2) { return(0 - 1); }
        if (n1 > n2) { return(1); }
        if (v1[i1] == 46) { i1 = i1 + 1; }
        if (v2[i2] == 46) { i2 = i2 + 1; }
        if (v1[i1] == 0 && v2[i2] == 0) { return(0); }
        if (v1[i1] == 0 && v2[i2] != 0) {
            // continue, n1 will be 0
        }
        if (v1[i1] != 0 && v2[i2] == 0) {
            // continue
        }
    }
return(0);
}

export fn version_satisfies(u8* installed, u8* required, u8* op) -> i64 {
    // An empty requirement means "any installed version satisfies".
    // Without this, unconstrained DEPENDS entries were always treated as
    // unsatisfied (compare_versions(version, "") > 0) and rebuilt every time.
    if (required == null || required[0] == 0) { return(1); }
    if (op[0] == 0 || strcmp(op, "=") == 0) {
        if (compare_versions(installed, required) == 0) { return(1); }
        return(0);
    }
    if (strcmp(op, ">=") == 0) {
        if (compare_versions(installed, required) >= 0) { return(1); }
        return(0);
    }
    if (strcmp(op, "<=") == 0) {
        if (compare_versions(installed, required) <= 0) { return(1); }
        return(0);
    }
    if (strcmp(op, ">") == 0) {
        if (compare_versions(installed, required) > 0) { return(1); }
        return(0);
    }
    if (strcmp(op, "<") == 0) {
        if (compare_versions(installed, required) < 0) { return(1); }
        return(0);
    }
    if (strcmp(op, "!=") == 0) {
        if (compare_versions(installed, required) != 0) { return(1); }
        return(0);
    }
    if (strcmp(op, "~") == 0) {
        if (compare_versions(installed, required) < 0) { return(0); }
        u64 maj = 0;
        u64 i = 0;
        while (required[i] != 0 && required[i] != 46) {
            if (required[i] >= 48 && required[i] <= 57) {
                maj = maj * 10 + (u64)(required[i] - 48);
            }
            i = i + 1;
        }
        u8 next_major[64];
        u8* nm = itoa((i64)(maj + 1), next_major*adr);
        if (compare_versions(installed, nm) < 0) { return(1); }
        return(0);
    }
    if (compare_versions(installed, required) == 0) { return(1); }
    return(0);
}

export fn upac_expand_url(u8* src, u8* ver, u8* dst, u64 dst_size) {
    if (dst_size == 0) { return; }
    dst[0] = 0;
    if (src == null) { return; }
    u64 slen = strlen(src);
    u64 si = 0;
    u64 di = 0;
    while (si < slen && di + 1 < dst_size) {
        if (src[si] == 36 && (si + 9) < slen &&
            src[si+1] == 123 && src[si+2] == 86 && src[si+3] == 69 && src[si+4] == 82 &&
            src[si+5] == 83 && src[si+6] == 73 && src[si+7] == 79 && src[si+8] == 78 && src[si+9] == 125) {
            u64 vi = 0;
            if (ver != null) {
                while (ver[vi] != 0 && di + 1 < dst_size) {
                    dst[di] = ver[vi];
                    di = di + 1;
                    vi = vi + 1;
                }
            }
            si = si + 10;
        } else {
            dst[di] = src[si];
            di = di + 1;
            si = si + 1;
        }
    }
    dst[di] = 0;
}

export fn upac_set_dep_op(Dependency* dep, u8 a, u8 b) {
    dep->op[0] = a;
    dep->op[1] = b;
    if (b == 0) { dep->op[1] = 0; dep->op[2] = 0; dep->op[3] = 0; }
    else { dep->op[2] = 0; dep->op[3] = 0; }
}

export fn upac_parse_dep_string(u8* raw, Dependency* dep) {
    dep->name[0] = 0;
    dep->op[0] = 0;
    dep->op[1] = 0;
    dep->ver[0] = 0;

    u8 buf[320];
    upac_copy_string(buf*adr, 320, raw);
    u8* s = upac_trim(buf*adr);

    i64 found = 0 - 1;
    u64 found_pos = 99999;
    u64 i = 0;
    while (s[i] != 0) {
        u8 c = s[i];
        u8 n = s[i + 1];
        i64 opid = 0 - 1;
        if (c == 62 && n == 61) { opid = 0; }
        else if (c == 60 && n == 61) { opid = 1; }
        else if (c == 33 && n == 61) { opid = 2; }
        else if (c == 62) { opid = 3; }
        else if (c == 60) { opid = 4; }
        else if (c == 61) { opid = 5; }
        else if (c == 126) { opid = 6; }
        if (opid >= 0) {
            if (i < found_pos) {
                found_pos = i;
                found = opid;
            }
        }
        i = i + 1;
    }

    if (found >= 0) {
        u64 nlen = found_pos;
        if (nlen > 255) { nlen = 255; }
        u64 j = 0;
        while (j < nlen) { dep->name[j] = s[j]; j = j + 1; }
        dep->name[j] = 0;

        u64 oplen = 1;
        if (found == 0) { upac_set_dep_op(dep, 62, 61); oplen = 2; }
        else if (found == 1) { upac_set_dep_op(dep, 60, 61); oplen = 2; }
        else if (found == 2) { upac_set_dep_op(dep, 33, 61); oplen = 2; }
        else if (found == 3) { upac_set_dep_op(dep, 62, 0); oplen = 1; }
        else if (found == 4) { upac_set_dep_op(dep, 60, 0); oplen = 1; }
        else if (found == 5) { upac_set_dep_op(dep, 61, 0); oplen = 1; }
        else if (found == 6) { upac_set_dep_op(dep, 126, 0); oplen = 1; }

        u8* ver = s + found_pos + oplen;
        upac_copy_string(dep->ver*adr, 64, ver);
        if (is_valid_pkg_name(dep->name*adr) == 0) {
            dep->name[0] = 0;
        }
    } else {
        upac_copy_string(dep->name*adr, 256, s);
        dep->op[0] = 0;
        if (is_valid_pkg_name(dep->name*adr) == 0) {
            dep->name[0] = 0;
        }
    }
}

export fn upac_parse_build_file(u8* path, Package* pkg) -> i64 {
pkg->name[0] = 0;
    pkg->ver[0] = 0;
    pkg->revision = 0;
    pkg->dep_count = 0;
    pkg->url[0] = 0;
    pkg->build_script[0] = 0;
i64 fd = sys_open(path, 0, 0);
    if (syscall_error((u64)fd) == 1) {
        print_string("[upac] cannot open build file: ");
        print_string(path);
        print_char(10);
        return(0 - 1);
    }

    u8* buf = malloc(4096);
    u8* line = malloc(4096);
if (buf == null || line == null) { if (buf != null) { mfree(buf); } if (line != null) { mfree(line); } sys_close((u64)fd); return(0 - 1); }
    u64 line_pos = 0;
    u64 script_pos = 0;
    u64 in_script = 0;
    i64 running = 1;

while (running == 1) {
        i64 n = sys_read((u64)fd, buf, 4096);
        if (n <= 0) { running = 0; }
        else {
            u64 bi = 0;
            while (bi < (u64)n) {
                u8 c = buf[bi];
                if (c == 10 || line_pos >= 4094) {
                    line[line_pos] = 0;
if (in_script == 0) {
                        if (upac_starts_with(line, "build()") == 1 || upac_starts_with(line, "install()") == 1 || upac_starts_with(line, "upac_install()") == 1) {
                            in_script = 1;
                        }
                    }

                    if (in_script == 1) {
                        u64 sl = strlen(line);
                        u64 k = 0;
                        while (k < sl && script_pos + 2 < 4096) {
                            pkg->build_script[script_pos] = line[k];
                            script_pos = script_pos + 1;
                            k = k + 1;
                        }
                        if (script_pos + 2 < 4096) {
                            pkg->build_script[script_pos] = 10;
                            script_pos = script_pos + 1;
                            pkg->build_script[script_pos] = 0;
                        }
                    } else {
                        u64 eq = 99999;
                        u64 i = 0;
                        while (line[i] != 0) { if (line[i] == 61 && eq == 99999) { eq = i; } i = i + 1; }
                        if (eq != 99999) {
                            line[eq] = 0;
                            u8* key = upac_trim(line);
                            u8* val = upac_trim(line + eq + 1);
                            key = upac_strip_quotes(key);
                            val = upac_strip_quotes(val);

                            if (strcmp(key, "NAME") == 0) {
                                if (is_valid_pkg_name(val) == 0) {
                                    print_string("[upac] Invalid package name\n");
                                    mfree(buf); mfree(line);
                                    sys_close((u64)fd);
                                    return(0 - 1);
                                }
                                upac_copy_string(pkg->name*adr, 256, val);
                            } else {
                                if (strcmp(key, "VERSION") == 0) {
                                    upac_copy_string(pkg->ver*adr, 64, val);
                                } else {
                                    if (strcmp(key, "REVISION") == 0) {
                                        pkg->revision = (i64)atoi(val);
                                    } else {
                                        if (strcmp(key, "URL") == 0) {
                                            upac_copy_string(pkg->url*adr, 512, val);
                                        } else {
                                            if (strcmp(key, "DEPENDS") == 0) {
if (val[0] != 0 && pkg->dep_count < 16) {
                                                    // Normalize spaces around version operators so
                                                    // "dep >= 1.0" is one dependency, not three tokens.
                                                    u8 depbuf[320];
                                                    u64 dpi = 0;
                                                    u64 vi = 0;
                                                    while (val[vi] != 0 && dpi < 318) {
                                                        u8 dc2 = val[vi];
                                                        if (dc2 == 32 || dc2 == 9) {
                                                            u64 ni = vi;
                                                            while (val[ni] == 32 || val[ni] == 9) { ni = ni + 1; }
                                                            u8 nc = val[ni];
                                                            u8 pc = 0;
                                                            if (dpi > 0) { pc = depbuf[dpi - 1]; }
                                                            if (nc == 62 || nc == 60 || nc == 33 || nc == 61 || nc == 126 ||
                                                                pc == 62 || pc == 60 || pc == 33 || pc == 61 || pc == 126) {
                                                                vi = ni;
                                                                continue;
                                                            }
                                                            depbuf[dpi] = 32; dpi = dpi + 1; vi = vi + 1; continue;
                                                        }
                                                        depbuf[dpi] = dc2; dpi = dpi + 1; vi = vi + 1;
                                                    }
                                                    depbuf[dpi] = 0;
                                                    u8* depval = depbuf*adr;
                                                    u64 di = 0;
                                                    u8* tok = malloc(320);
                                                    if (tok == null) { }
                                                    else {
                                                    u64 tpos = 0;
                                                    while (1) {
                                                        u8 dc = depval[di];
                                                        if (dc == 32 || dc == 9 || dc == 0) {
                                                            tok[tpos] = 0;
                                                            if (tpos > 0 && pkg->dep_count < 16) {
u8* dt = upac_trim(tok);
                                                                dt = upac_strip_quotes(dt);
Dependency dtmp;
                                                                upac_parse_dep_string(dt, dtmp*adr);
                                                                i64 di2 = pkg->dep_count;
                                                                u8* dpb = (u8*)pkg;
                                                                dpb = dpb + 328 + ((u64)di2 * 324);
                                                                u8* spb = (u8*)dtmp*adr;
                                                                u64 cpi = 0;
                                                                while (cpi < 324) { dpb[cpi] = spb[cpi]; cpi = cpi + 1; }
                                                                if (dpb[0] != 0) {
                                                                    pkg->dep_count = pkg->dep_count + 1;
                                                                }
                                                            }
                                                            tpos = 0;
                                                            if (dc == 0) { break; }
                                                        } else {
                                                            if (tpos < 319) { tok[tpos] = dc; tpos = tpos + 1; }
                                                        }
                                                        di = di + 1;
                                                    }
                                                    mfree(tok);
                                                    }
                                                }
}
                                        }
                                    }
                                }
                            }
                        }
                    }

                    line_pos = 0;
                } else {
                    if (c != 13) {
                        line[line_pos] = c;
                        line_pos = line_pos + 1;
                    }
                }
                bi = bi + 1;
            }
        }
    }
sys_close((u64)fd);
    mfree(buf);
    mfree(line);
if (pkg->name[0] == 0) {
        print_string("[upac] Invalid build file (missing NAME): ");
        print_string(path);
        print_char(10);
        return(0 - 1);
    }
    return(0);
}
