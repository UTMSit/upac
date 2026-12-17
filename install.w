sc.true

#import <syscall>
#import <string>
#import <io>
#import <mem>
#import <unistd>
#import <process>
#import "sysx"
#import "util"
#import "upac"
#import "build"
#import "db"
#import "repo"
#import "archive"
#import "net"

const UPAC_MAX_TX = 256;

sect.tx
    u8* nodes = null;
    i64 count = 0;
    i64 order[256];
    i64 order_count = 0;
EOS

fn tx_node_ptr(i64 idx) -> u8* {
    return(tx:nodes + ((u64)idx * 920));
}

export fn upac_tx_reset() {
    if (tx:nodes == null) {
        tx:nodes = malloc(256 * 920);
    }
    tx:count = 0;
    tx:order_count = 0;
}

export fn upac_tx_find(u8* name) -> i64 {
    i64 i = 0;
    while (i < tx:count) {
        if (strcmp(tx_node_ptr(i), name) == 0) {
            return(i);
        }
        i = i + 1;
    }
    return(0 - 1);
}

export fn upac_tx_add(u8* name, u8* path) -> i64 {
    i64 idx = upac_tx_find(name);
    if (idx >= 0) { return(idx); }
    if (tx:count >= UPAC_MAX_TX) {
        print_string("[upac] Transaction graph overflow\n");
        return(0 - 1);
    }
    idx = tx:count;
    upac_copy_string(tx_node_ptr(idx), 256, name);
    if (path != null) { upac_copy_string((tx_node_ptr(idx) + 256), 512, path); }
    else { (tx_node_ptr(idx) + 256)[0] = 0; }
    i64* depc = (i64*)(tx_node_ptr(idx) + 896);
    depc[0] = 0;
    u64* visp = (u64*)(tx_node_ptr(idx) + 904);
    visp[0] = 0;
    u64* insp = (u64*)(tx_node_ptr(idx) + 912);
    insp[0] = 0;
    tx:count = tx:count + 1;
    return(idx);
}

export fn upac_tx_build_pkg(Package* pkg, i64* out_idx) -> i64 {
    i64 idx = upac_tx_add(pkg->name*adr, null);
    if (idx < 0) { return(0 - 1); }
    u64* vischk = (u64*)(tx_node_ptr(idx) + 904);
    if (vischk[0] == 1) {
        out_idx[0] = idx;
        return(0);
    }
    u64* inschk = (u64*)(tx_node_ptr(idx) + 912);
    if (inschk[0] == 1) {
        print_string("[upac] Circular dependency detected: ");
        print_string(pkg->name*adr);
        print_char(10);
        return(0 - 1);
    }
    u64* insp2 = (u64*)(tx_node_ptr(idx) + 912);
    insp2[0] = 1;

    i64 i = 0;
    while (i < pkg->dep_count && upac_no_deps_on() == 0) {
        u8* depb = (u8*)pkg;
        depb = depb + 328 + ((u64)i * 324);
        Dependency* dep = depb;
        if (dep->name[0] != 0) {
            InstalledPackage installed;
            if (upac_db_find(dep->name*adr, installed*adr) == 0) {
                if (version_satisfies(installed.ver*adr, dep->ver*adr, dep->op*adr) == 1) {
                    i = i + 1;
                    continue;
                }
            }

            u8 dep_path[512];
            upac_copy_string(dep_path*adr, 512, dep->name*adr);

            i64 dep_idx = upac_tx_find(dep->name*adr);
            if (dep_idx < 0) {
                u8* depbuf = upac_pkg_alloc();
                if (depbuf == null) { return(0 - 1); }
                Package* deppkg = depbuf;
                if (upac_load_package_pref(dep_path*adr, deppkg) < 0) {
                    print_string("[upac] Cannot find dependency: ");
                    print_string(dep->name*adr);
                    print_char(10);
                    upac_pkg_free(depbuf);
                    return(0 - 1);
                }
                if (upac_tx_build_pkg(deppkg, dep_idx*adr) != 0) {
                    upac_pkg_free(depbuf);
                    return(0 - 1);
                }
                upac_pkg_free(depbuf);
            } else {
                u64* dins = (u64*)(tx_node_ptr(dep_idx) + 912);
                if (dins[0] == 1) {
                    print_string("[upac] Circular dependency detected: ");
                    print_string(dep->name*adr);
                    print_char(10);
                    return(0 - 1);
                }
            }

            i64* dcptr = (i64*)(tx_node_ptr(idx) + 896);
            if (dcptr[0] < 16) {
                i64* dips = (i64*)(tx_node_ptr(idx) + 768);
                dips[dcptr[0]] = dep_idx;
                dcptr[0] = dcptr[0] + 1;
            }
        }
        i = i + 1;
    }

    u64* insp3 = (u64*)(tx_node_ptr(idx) + 912);
    insp3[0] = 0;
    u64* visp2 = (u64*)(tx_node_ptr(idx) + 904);
    visp2[0] = 1;
    tx:order[tx:order_count] = idx;
    tx:order_count = tx:order_count + 1;
    out_idx[0] = idx;
    return(0);
}

export fn upac_find_file_owner(u8* filepath, u8* owner_out, u64 owner_out_size) -> i64 {
    owner_out[0] = 0;
    DIR* dir = opendir("/var/lib/upac/files");
    if (dir == null) { return(0 - 1); }

    u8* entry = readdir(dir);
    while (entry != null) {
        if (entry[0] != 46) {
            u8 list_path[1024];
            upac_path_join2(list_path*adr, 1024, "/var/lib/upac/files", entry);
            i64 fd = sys_open(list_path*adr, 0, 0);
            if (syscall_error((u64)fd) == 0) {
                u8 buf[4096];
                u8 line[1024];
                u64 line_pos = 0;
                i64 found = 0;
                i64 running = 1;
                while (running == 1 && found == 0) {
                    i64 n = sys_read((u64)fd, buf*adr, 4096);
                    if (n <= 0) { running = 0; }
                    else {
                        u64 bi = 0;
                        while (bi < (u64)n && found == 0) {
                            u8 c = buf[bi];
                            if (c == 10) {
                                line[line_pos] = 0;
                                if (strcmp(line*adr, filepath) == 0) { found = 1; }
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
                if (found == 0 && line_pos > 0) {
                    line[line_pos] = 0;
                    if (strcmp(line*adr, filepath) == 0) { found = 1; }
                }
                sys_close((u64)fd);
                if (found == 1) {
                    upac_copy_string(owner_out, owner_out_size, entry);
                    closedir(dir);
                    return(0);
                }
            }
        }
        entry = readdir(dir);
    }
    closedir(dir);
    return(0 - 1);
}

export fn upac_copy_file(u8* src, u8* dst, u8* files_list_path) -> i64 {
    i64 in_fd = sys_open(src, 0, 0);
    if (syscall_error((u64)in_fd) == 1) { return(0 - 1); }

    i64 out_fd = sys_open(dst, 577, 420);
    if (syscall_error((u64)out_fd) == 1) {
        sys_close((u64)in_fd);
        return(0 - 1);
    }

    u8 buf[8192];
    i64 ok = 0;
    i64 running = 1;
    while (running == 1) {
        i64 n = sys_read((u64)in_fd, buf*adr, 8192);
        if (n < 0) { ok = 0 - 1; running = 0; }
        else if (n == 0) { running = 0; }
        else {
            u64 written = 0;
            while (written < (u64)n) {
                u64 w = sys_write((u64)out_fd, buf*adr + written, (u64)n - written);
                if (syscall_error(w) == 1) { ok = 0 - 1; written = (u64)n; running = 0; }
                else { written = written + w; }
            }
        }
    }

    // preserve source mode
    u8 st[144];
    u64 sr = upac_sys_stat(src, st*adr);
    if (syscall_error(sr) == 0) {
        u32* mode_ptr = st*adr + 24;
        u32 mode = mode_ptr[0];
        sys_chmod(dst, (u64)(mode & 4095));
    }

    sys_close((u64)in_fd);
    sys_close((u64)out_fd);

    if (ok == 0 && files_list_path != null) {
        u8 line[1024];
        upac_copy_string(line*adr, 1024, dst);
        u64 l = strlen(line*adr);
        if (l + 2 < 1024) { line[l] = 10; line[l+1] = 0; }
        upac_append_file(files_list_path, line*adr);
    }
    return(ok);
}

export fn upac_copy_tree(u8* src, u8* dst, u8* files_list_path, u8* current_pkg) -> i64 {
    DIR* dir = opendir(src);
    if (dir == null) { return(0 - 1); }

    u8* entry = readdir(dir);
    while (entry != null) {
        if (strcmp(entry, ".") != 0 && strcmp(entry, "..") != 0) {
            u8* src_path = malloc(1024);
            u8* dst_path = malloc(1024);
            if (src_path == null || dst_path == null) {
                if(src_path)mfree(src_path); if(dst_path)mfree(dst_path);
                closedir(dir);
                return(0 - 1);
            }
            upac_path_join2(src_path, 1024, src, entry);
            upac_path_join2(dst_path, 1024, dst, entry);

            u8 st[144];
            u64 sr = upac_sys_stat(src_path, st*adr);
            if (syscall_error(sr) == 0) {
                u32* mode_ptr = st*adr + 24;
                u32 mode = mode_ptr[0];
                u64 is_dir = 0;
                u64 is_reg = 0;
                if ((mode & 61440) == 16384) { is_dir = 1; }
                if ((mode & 61440) == 32768) { is_reg = 1; }

                if (is_dir == 1) {
                    upac_mkdir_p(dst_path);
                    upac_copy_tree(src_path, dst_path, files_list_path, current_pkg);
                } else {
                    // symlink check via lstat
                    u8 lst[144];
                    u64 lr = upac_sys_lstat(src_path, lst*adr);
                    u64 is_lnk = 0;
                    if (syscall_error(lr) == 0) {
                        u32* lmode_ptr = lst*adr + 24;
                        u32 lmode = lmode_ptr[0];
                        if ((lmode & 61440) == 40960) { is_lnk = 1; }
                    }

                    if (is_lnk == 1) {
                        u8 link_target[1024];
                        u64 rl = sys_readlink(src_path, link_target*adr, 1023);
                        if (syscall_error(rl) == 0) {
                            link_target[rl] = 0;
                            u8 dst_st[144];
                            if (syscall_error(upac_sys_lstat(dst_path, dst_st*adr)) == 0) {
                                sys_unlink(dst_path);
                            }
                            u64 sret = sys_symlink(link_target*adr, dst_path);
                            if (syscall_error(sret) == 1) {
                                print_string("[upac] Warning: cannot create symlink ");
                                print_string(dst_path);
                                print_char(10);
                            } else if (files_list_path != null) {
                                u8 line[1024];
                                upac_copy_string(line*adr, 1024, dst_path);
                                u64 l = strlen(line*adr);
                                if (l + 2 < 1024) { line[l] = 10; line[l+1] = 0; }
                                upac_append_file(files_list_path, line*adr);
                            }
                        }
                    } else if (is_reg == 1) {
                        u8 owner[256];
                        if (upac_find_file_owner(dst_path, owner*adr, 256) == 0) {
                            if (current_pkg != null && strcmp(owner*adr, current_pkg) != 0) {
                                print_string("[upac] Conflict: ");
                                print_string(dst_path);
                                print_string(" owned by ");
                                print_string(owner*adr);
                                print_char(10);
                            }
                        }
                        upac_copy_file(src_path, dst_path, files_list_path);
                    }
                }
            }
        }
        mfree(src_path);
        mfree(dst_path);
        entry = readdir(dir);
    }
    closedir(dir);
    return(0);
}

export fn upac_normalize_github_url(u8* src, u8* dst, u64 dst_size) {
    if (dst_size == 0) { return; }
    dst[0] = 0;
    if (src == null) { return; }
    // simple safe copy; skip broken github normalization for now
    upac_copy_string(dst, dst_size, src);
}

export fn upac_fetch_source(Package* pkg, u8* dest_dir) -> i64 {
    if (pkg->url[0] == 0) {
        print_string("[upac] No URL specified, skipping download\n");
        return(0);
    }

    u8* final_url = malloc(1024);
    u8* normalized = malloc(1024);
    u8* dest_path = malloc(1024);
    u8* cmd = malloc(4096);
    u8* ecmd = malloc(4096);
    if (final_url == null || normalized == null || dest_path == null || cmd == null || ecmd == null) {
        if(final_url!=null){mfree(final_url);} if(normalized!=null){mfree(normalized);} if(dest_path!=null){mfree(dest_path);} if(cmd!=null){mfree(cmd);} if(ecmd!=null){mfree(ecmd);}
        return(0 - 1);
    }
    final_url[0]=0; normalized[0]=0; dest_path[0]=0; cmd[0]=0; ecmd[0]=0;
    upac_normalize_github_url(pkg->url*adr, normalized, 1024);
    upac_expand_url(normalized, pkg->ver*adr, final_url, 1024);
    upac_mkdir_p(dest_dir);

    u8* filename = "source.tar.gz";
    u8 fnamebuf[1024];
    fnamebuf[0] = 0;
    u64 i = 0;
    u64 last = 99999;
    while (final_url[i] != 0) {
        if (final_url[i] == 47) { last = i; }
        i = i + 1;
    }
    if (last != 99999) { filename = final_url + last + 1; }
    // Strip query/fragment so the cached filename matches the archive
    // extension used by upac_extract_archive().
    upac_copy_string(fnamebuf*adr, 1024, filename);
    i = 0;
    while (fnamebuf[i] != 0) {
        if (fnamebuf[i] == 63 || fnamebuf[i] == 35) { fnamebuf[i] = 0; break; }
        i = i + 1;
    }
    if (fnamebuf[0] != 0) { filename = fnamebuf*adr; }

    upac_path_join2(dest_path, 1024, dest_dir, filename);

    if (upac_file_exists(dest_path) == 1) {
        print_string("[upac] Source already downloaded: ");
        print_string(filename);
        print_char(10);
        mfree(final_url); mfree(normalized); mfree(dest_path); mfree(cmd); mfree(ecmd);
        return(0);
    }

    print_string("[upac] Downloading ");
    print_string(final_url);
    print_char(10);

    i64 dlrc = 0;
    if (upac_starts_with(final_url, "http://") == 1) {
        dlrc = upac_http_get(final_url, dest_path);
    } else {
        upac_copy_string(cmd, 4096, "curl -fL -o '");
        u64 cl = strlen(cmd);
        u64 k = 0;
        while (dest_path[k] != 0 && cl + 1 < 4096) { cmd[cl] = dest_path[k]; cl = cl + 1; k = k + 1; }
        cmd[cl] = 39; cl = cl + 1;
        cmd[cl] = 32; cl = cl + 1;
        cmd[cl] = 39; cl = cl + 1;
        k = 0;
        while (final_url[k] != 0 && cl + 2 < 4096) { cmd[cl] = final_url[k]; cl = cl + 1; k = k + 1; }
        cmd[cl] = 39; cl = cl + 1;
        cmd[cl] = 0;

        // wget fallback for images that do not ship curl.
        upac_copy_string(ecmd, 4096, "wget -q -O '");
        cl = strlen(ecmd);
        k = 0;
        while (dest_path[k] != 0 && cl + 1 < 4096) { ecmd[cl] = dest_path[k]; cl = cl + 1; k = k + 1; }
        ecmd[cl] = 39; cl = cl + 1;
        ecmd[cl] = 32; cl = cl + 1;
        ecmd[cl] = 39; cl = cl + 1;
        k = 0;
        while (final_url[k] != 0 && cl + 2 < 4096) { ecmd[cl] = final_url[k]; cl = cl + 1; k = k + 1; }
        ecmd[cl] = 39; cl = cl + 1;
        ecmd[cl] = 0;

        if (process_exec_shell_wait("command -v curl >/dev/null 2>&1") == 0) {
            dlrc = upac_run_cmd(cmd);
        } else {
            dlrc = upac_run_cmd(ecmd);
        }
    }

    if (dlrc != 0) {
        print_string("[upac] Failed to download source\n");
        sys_unlink(dest_path);
        mfree(final_url); mfree(normalized); mfree(dest_path); mfree(cmd); mfree(ecmd);
        return(0 - 1);
    }

        print_string("[upac] Extracting ");
    print_string(filename);
    print_char(10);

    i64 rc = upac_extract_archive(dest_path, dest_dir);
    mfree(final_url); mfree(normalized); mfree(dest_path); mfree(cmd); mfree(ecmd);
    if (rc != 0) {
        print_string("[upac] Failed to extract source\n");
        return(0 - 1);
    }
    return(0);
}

export fn upac_build_package(Package* pkg, u8* build_dir) -> i64 {
    u8* script_path = malloc(1024);
    u8* script = malloc(16384);
    u8* cmd = malloc(2048);
    if (script_path == null || script == null || cmd == null) {
        if(script_path)mfree(script_path); if(script)mfree(script); if(cmd)mfree(cmd);
        return(0 - 1);
    }
    upac_path_join2(script_path, 1024, build_dir, "upac-build.sh");

    upac_copy_string(script, 16384, "#!/bin/sh\nset -e\ncd '");
    u64 sl = strlen(script);
    u64 k = 0;
    while (build_dir[k] != 0 && sl + 2 < 16384) { script[sl] = build_dir[k]; sl = sl + 1; k = k + 1; }
    script[sl] = 39; sl = sl + 1;
    script[sl] = 10; sl = sl + 1;
    script[sl] = 10; sl = sl + 1;
    k = 0;
    while (pkg->build_script[k] != 0 && sl + 1 < 16384) { script[sl] = pkg->build_script[k]; sl = sl + 1; k = k + 1; }
    u8* tail = "\nif type build >/dev/null 2>&1; then\nbuild\nfi\n";
    k = 0;
    while (tail[k] != 0 && sl + 1 < 16384) { script[sl] = tail[k]; sl = sl + 1; k = k + 1; }
    script[sl] = 0;

    if (upac_write_file(script_path, script) != 0) {
        print_string("[upac] cannot create build script\n");
        mfree(script_path); mfree(script); mfree(cmd);
        return(0 - 1);
    }
    sys_chmod(script_path, 493);

    print_string("[upac] Building ");
    print_string(pkg->name*adr);
    print_char(45);
    print_string(pkg->ver*adr);
    print_char(10);

    upac_copy_string(cmd, 2048, "/bin/sh '");
    u64 cl = strlen(cmd);
    k = 0;
    while (script_path[k] != 0 && cl + 2 < 2048) { cmd[cl] = script_path[k]; cl = cl + 1; k = k + 1; }
    cmd[cl] = 39; cl = cl + 1;
    cmd[cl] = 0;

    i64 rc = upac_run_cmd(cmd);
    mfree(cmd); mfree(script_path); mfree(script);
    if (rc != 0) {
        print_string("[upac] Build failed for ");
        print_string(pkg->name*adr);
        print_char(10);
        return(0 - 1);
    }
    return(0);
}


fn upac_sb_append(u8* buf, u64 cap, u64* pos, u8* s) {
    u64 i = 0;
    u64 p = pos[0];
    while (s[i] != 0 && p + 1 < cap) {
        buf[p] = s[i];
        p = p + 1;
        i = i + 1;
    }
    buf[p] = 0;
    pos[0] = p;
}

fn upac_sb_append_char(u8* buf, u64 cap, u64* pos, u8 c) {
    u64 p = pos[0];
    if (p + 1 < cap) {
        buf[p] = c;
        buf[p + 1] = 0;
        pos[0] = p + 1;
    }
}


export fn upac_install_single_package(Package* pkg, u8* install_dir) -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] Must be run as root to install packages\n");
        return(0 - 1);
    }

    upac_db_init();

    u8* build_dir = malloc(1024);
    u8* staging_dir = malloc(1024);
    u8* rmcmd = malloc(4096);
    if (build_dir == null || staging_dir == null || rmcmd == null) {
        if (build_dir!=null){mfree(build_dir);} if (staging_dir!=null){mfree(staging_dir);} if (rmcmd!=null){mfree(rmcmd);}
        return(0 - 1);
    }
    // Scope build dirs by UID so a root-run build never leaves files that
    // block later user-run builds (and vice versa).
    u8 uidbuf[32];
    u8* uidstr = itoa((i64)sys_getuid(), uidbuf*adr);
    u8 buildroot[128];
    u8 stagingroot[128];
    u64 n = 0;
    u8* p = "/tmp/upac-build-";
    while (p[0] != 0) { buildroot[n] = p[0]; n = n + 1; p = p + 1; }
    p = uidstr;
    while (p[0] != 0) { buildroot[n] = p[0]; n = n + 1; p = p + 1; }
    buildroot[n] = 0;
    n = 0; p = "/tmp/upac-staging-";
    while (p[0] != 0) { stagingroot[n] = p[0]; n = n + 1; p = p + 1; }
    p = uidstr;
    while (p[0] != 0) { stagingroot[n] = p[0]; n = n + 1; p = p + 1; }
    stagingroot[n] = 0;

    upac_copy_string(build_dir, 1024, buildroot);
    u64 bl = strlen(build_dir);
    build_dir[bl] = 47; bl = bl + 1;
    u64 k = 0;
    while (pkg->name[k] != 0 && bl + 1 < 1024) { build_dir[bl] = pkg->name[k]; bl = bl + 1; k = k + 1; }
    build_dir[bl] = 45; bl = bl + 1;
    k = 0;
    while (pkg->ver[k] != 0 && bl + 1 < 1024) { build_dir[bl] = pkg->ver[k]; bl = bl + 1; k = k + 1; }
    build_dir[bl] = 0;

    upac_copy_string(staging_dir, 1024, stagingroot);
    bl = strlen(staging_dir);
    staging_dir[bl] = 47; bl = bl + 1;
    k = 0;
    while (pkg->name[k] != 0 && bl + 1 < 1024) { staging_dir[bl] = pkg->name[k]; bl = bl + 1; k = k + 1; }
    staging_dir[bl] = 45; bl = bl + 1;
    k = 0;
    while (pkg->ver[k] != 0 && bl + 1 < 1024) { staging_dir[bl] = pkg->ver[k]; bl = bl + 1; k = k + 1; }
    staging_dir[bl] = 0;

    upac_mkdir_p(buildroot);
    upac_mkdir_p(stagingroot);

    upac_copy_string(rmcmd, 4096, "rm -rf '");
    u64 rl = strlen(rmcmd);
    u64 ki = 0;
    while (build_dir[ki] != 0 && rl + 1 < 4096) { rmcmd[rl] = build_dir[ki]; rl = rl + 1; ki = ki + 1; }
    rmcmd[rl] = 39; rl = rl + 1;
    rmcmd[rl] = 32; rl = rl + 1;
    rmcmd[rl] = 39; rl = rl + 1;
    ki = 0;
    while (staging_dir[ki] != 0 && rl + 2 < 4096) { rmcmd[rl] = staging_dir[ki]; rl = rl + 1; ki = ki + 1; }
    rmcmd[rl] = 39; rl = rl + 1;
    rmcmd[rl] = 0;
    upac_run_cmd(rmcmd);
    upac_mkdir_p(build_dir);
    upac_mkdir_p(staging_dir);
    sys_chmod(build_dir, 511);
    sys_chmod(staging_dir, 511);

    // Binary mode: if a matching binary package exists, download
    // and extract it into the staging dir instead of fetching
    // source and building. The copy-to-live + database tail below
    // is shared with source builds.
    u8 binrel[512];
    i64 do_build = 1;
    if (upac_bin_recipe_for(pkg, binrel*adr, 512) == 0) {
        u8* binurl = malloc(1024);
        u8* bindest = malloc(1024);
        u8* bincmd = malloc(4096);
        u8* binecmd = malloc(4096);
        if (binurl == null || bindest == null || bincmd == null || binecmd == null) {
            if (binurl != null) { mfree(binurl); }
            if (bindest != null) { mfree(bindest); }
            if (bincmd != null) { mfree(bincmd); }
            if (binecmd != null) { mfree(binecmd); }
            mfree(build_dir); mfree(staging_dir); mfree(rmcmd);
            return(0 - 1);
        }
        upac_bin_tarball_url(binrel*adr, pkg, binurl, 1024);
        // destination filename = last URL path component
        u64 ui = 0;
        u64 ulast = 99999;
        while (binurl[ui] != 0) {
            if (binurl[ui] == 47) { ulast = ui; }
            ui = ui + 1;
        }
        // Cache downloaded tarballs under /var/cache/upac/binpkgs;
        // only this package's tarball is ever fetched.
        upac_mkdir_p("/var/cache/upac/binpkgs");
        upac_path_join2(bindest, 1024, "/var/cache/upac/binpkgs", binurl + ulast + 1);
        i64 bin_ok = 1;
        if (upac_file_exists(bindest) == 1) {
            print_string("[upac] Binary package already downloaded: ");
            print_string(binurl + ulast + 1);
            print_char(10);
        } else {
        print_string("[upac] Installing binary ");
        print_string(pkg->name*adr);
        print_char(45);
        print_string(pkg->ver*adr);
        print_char(10);
        print_string("[upac] Downloading ");
        print_string(binurl);
        print_char(10);
        upac_copy_string(bincmd, 4096, "curl -fL -o '");
        u64 cl2 = strlen(bincmd);
        u64 kk = 0;
        while (bindest[kk] != 0 && cl2 + 1 < 4096) { bincmd[cl2] = bindest[kk]; cl2 = cl2 + 1; kk = kk + 1; }
        bincmd[cl2] = 39; cl2 = cl2 + 1;
        bincmd[cl2] = 32; cl2 = cl2 + 1;
        bincmd[cl2] = 39; cl2 = cl2 + 1;
        kk = 0;
        while (binurl[kk] != 0 && cl2 + 2 < 4096) { bincmd[cl2] = binurl[kk]; cl2 = cl2 + 1; kk = kk + 1; }
        bincmd[cl2] = 39; cl2 = cl2 + 1;
        bincmd[cl2] = 0;
        upac_copy_string(binecmd, 4096, "wget -q -O '");
        cl2 = strlen(binecmd);
        kk = 0;
        while (bindest[kk] != 0 && cl2 + 1 < 4096) { binecmd[cl2] = bindest[kk]; cl2 = cl2 + 1; kk = kk + 1; }
        binecmd[cl2] = 39; cl2 = cl2 + 1;
        binecmd[cl2] = 32; cl2 = cl2 + 1;
        binecmd[cl2] = 39; cl2 = cl2 + 1;
        kk = 0;
        while (binurl[kk] != 0 && cl2 + 2 < 4096) { binecmd[cl2] = binurl[kk]; cl2 = cl2 + 1; kk = kk + 1; }
        binecmd[cl2] = 39; cl2 = cl2 + 1;
        binecmd[cl2] = 0;
        i64 dlrc2 = 0;
        if (process_exec_shell_wait("command -v curl >/dev/null 2>&1") == 0) {
            dlrc2 = upac_run_cmd(bincmd);
        } else {
            dlrc2 = upac_run_cmd(binecmd);
        }
        if (dlrc2 != 0) {
            print_string("[upac] No binary package available, falling back to source build\n");
            sys_unlink(bindest);
            bin_ok = 0;
        }
        }
        if (bin_ok == 1) {
            if (upac_extract_archive(bindest, staging_dir) != 0) {
                print_string("[upac] Binary package extraction failed, falling back to source build\n");
                sys_unlink(bindest);
                bin_ok = 0;
            }
        }
        mfree(binurl); mfree(bindest); mfree(bincmd); mfree(binecmd);
        if (bin_ok == 1) { do_build = 0; }
    }

    if (do_build == 1 && pkg->url[0] != 0) {
        if (upac_fetch_source(pkg, build_dir) != 0) {
            print_string("[upac] Failed to fetch source for ");
            print_string(pkg->name*adr);
            print_char(10);
            return(0 - 1);
        }
    }

    if (do_build == 1 && pkg->build_script[0] != 0) {
        u8* script_path = malloc(1024);
        u8* script = malloc(32768);
        if (script_path == null || script == null) {
            if(script_path)mfree(script_path); if(script)mfree(script);
            mfree(build_dir); mfree(staging_dir); mfree(rmcmd);
            return(0 - 1);
        }
        upac_path_join2(script_path, 1024, build_dir, "upac-build-install.sh");
        u64 sp = 0;
        script[0] = 0;
        upac_sb_append(script, 32768, sp*adr, "#!/bin/sh\n");
        upac_sb_append(script, 32768, sp*adr, "set -e\n");
        upac_sb_append(script, 32768, sp*adr, "export UPAC_JOBS=4\n");
        upac_sb_append(script, 32768, sp*adr, "export DESTDIR='");
        upac_sb_append(script, 32768, sp*adr, staging_dir);
        upac_sb_append(script, 32768, sp*adr, "'\n");
        // Detect the extracted dir via find, filtering the build dir
        // itself out: wand find ignores -mindepth and prints the start
        // directory first, which would cd to the wrong place for
        // nested tarballs. (A for-glob loop also failed under the
        // guest sfsh with a spurious "expected fi" parse error, and
        // sfsh does not expand partially-quoted glob patterns.)
        upac_sb_append(script, 32768, sp*adr, "EXTRACTED_DIR=$(find '");
        upac_sb_append(script, 32768, sp*adr, build_dir);
        upac_sb_append(script, 32768, sp*adr, "' -maxdepth 1 -mindepth 1 -type d | grep -v '^");
        upac_sb_append(script, 32768, sp*adr, build_dir);
        upac_sb_append(script, 32768, sp*adr, "$' | head -1)\n");
        upac_sb_append(script, 32768, sp*adr, "if [ -z ");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "$EXTRACTED_DIR");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, " ]; then\n");
        upac_sb_append(script, 32768, sp*adr, "cd '");
        upac_sb_append(script, 32768, sp*adr, build_dir);
        upac_sb_append(script, 32768, sp*adr, "'\nelse\n");
        upac_sb_append(script, 32768, sp*adr, "cd ");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "$EXTRACTED_DIR");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "\nfi\n\n");
        upac_sb_append(script, 32768, sp*adr, pkg->build_script*adr);
        upac_sb_append(script, 32768, sp*adr, "\nif type build >/dev/null 2>&1; then\nbuild\nfi\n");
        // build() may leave the shell in a subdirectory (the common
        // meson/cmake pattern cds into build/). Restore the source
        // dir before upac_install so both phases start from the same
        // place and install functions can safely 'cd build' again.
        upac_sb_append(script, 32768, sp*adr, "if [ -z ");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "$EXTRACTED_DIR");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, " ]; then\n");
        upac_sb_append(script, 32768, sp*adr, "cd '");
        upac_sb_append(script, 32768, sp*adr, build_dir);
        upac_sb_append(script, 32768, sp*adr, "'\nelse\n");
        upac_sb_append(script, 32768, sp*adr, "cd ");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "$EXTRACTED_DIR");
        upac_sb_append_char(script, 32768, sp*adr, 34);
        upac_sb_append(script, 32768, sp*adr, "\nfi\n");
        upac_sb_append(script, 32768, sp*adr, "if type upac_install >/dev/null 2>&1; then\n");
        upac_sb_append(script, 32768, sp*adr, "upac_install $DESTDIR\n");
        upac_sb_append(script, 32768, sp*adr, "else\n");
        upac_sb_append(script, 32768, sp*adr, "install $DESTDIR\n");
        upac_sb_append(script, 32768, sp*adr, "fi\n");

        if (upac_write_file(script_path, script) != 0) {
            print_string("[upac] cannot create build script\n");
            mfree(script_path); mfree(script);
            mfree(build_dir); mfree(staging_dir); mfree(rmcmd);
            return(0 - 1);
        }
        sys_chmod(script_path, 493);
        mfree(script);

        print_string("[upac] Building ");
        print_string(pkg->name*adr);
        print_char(45);
        print_string(pkg->ver*adr);
        print_char(10);

        u8* cmd = malloc(2048);
        if (cmd == null) { return(0 - 1); }
        upac_copy_string(cmd, 2048, "cd '");
        u64 cl = strlen(cmd);
        k = 0; while (build_dir[k] != 0 && cl + 1 < 2048) { cmd[cl] = build_dir[k]; cl = cl + 1; k = k + 1; }
        u8* tail = "' && /bin/sh ./upac-build-install.sh";
        k = 0; while (tail[k] != 0 && cl + 1 < 2048) { cmd[cl] = tail[k]; cl = cl + 1; k = k + 1; }
        cmd[cl] = 0;

        i64 rc = upac_run_cmd(cmd);
        mfree(cmd);
        mfree(script_path);
        if (rc != 0) {
            print_string("[upac] Build/install failed for ");
            print_string(pkg->name*adr);
            print_char(10);
            mfree(build_dir); mfree(staging_dir); mfree(rmcmd);
            return(0 - 1);
        }
    }

    upac_mkdir_p("/var/lib/upac/files");
    u8 files_list_path[1024];
    upac_path_join2(files_list_path*adr, 1024, "/var/lib/upac/files", pkg->name*adr);

    // clear existing file list
    i64 flfd = sys_open(files_list_path*adr, 577, 420);
    if (syscall_error((u64)flfd) == 0) { sys_close((u64)flfd); }

    print_string("[upac] Installing ");
    print_string(pkg->name*adr);
    print_char(45);
    print_string(pkg->ver*adr);
    print_string(" to ");
    print_string(install_dir);
    print_char(10);

    if (upac_copy_tree(staging_dir, install_dir, files_list_path*adr, pkg->name*adr) != 0) {
        print_string("[upac] Failed to copy files\n");
        sys_unlink(files_list_path*adr);
        return(0 - 1);
    }

    InstalledPackage installed;
    upac_copy_string(installed.name*adr, 256, pkg->name*adr);
    upac_copy_string(installed.ver*adr, 64, pkg->ver*adr);
    installed.revision = pkg->revision;
    upac_copy_string(installed.install_path*adr, 512, install_dir);

    if (upac_db_add(installed*adr) != 0) {
        print_string("[upac] Failed to update database\n");
        return(0 - 1);
    }

    print_string("[upac] Installed ");
    print_string(pkg->name*adr);
    print_char(45);
    print_string(pkg->ver*adr);
    print_string("-r");
    upac_print_u64((u64)pkg->revision);
    print_char(10);
    return(0);
}

export fn upac_install_package(Package* pkg, u8* install_dir) -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] Must be run as root to install packages\n");
        return(0 - 1);
    }

    upac_db_init();

    i64 db_lock_fd = upac_db_lock();
    if (db_lock_fd < 0) {
        print_string("[upac] Failed to lock database\n");
        return(0 - 1);
    }

    if (upac_no_deps_on() == 1) {
        print_string("[upac] --no-dependencies: installing ");
        print_string(pkg->name*adr);
        print_string(" without dependencies\n");
    }
    upac_tx_reset();
    i64 root_idx = 0;
    if (upac_tx_build_pkg(pkg, root_idx*adr) != 0) {
        upac_db_unlock(db_lock_fd);
        return(0 - 1);
    }
    i64 i = 0;
    while (i < tx:order_count) {
        i64 idx = tx:order[i];
        if (strcmp(tx_node_ptr(idx), pkg->name*adr) == 0) {
            if (upac_install_single_package(pkg, install_dir) != 0) {
                upac_db_unlock(db_lock_fd);
                return(0 - 1);
            }
        } else {
            u8 dep_path[512];
            upac_copy_string(dep_path*adr, 512, tx_node_ptr(idx));
            u8* depbuf2 = upac_pkg_alloc();
            if (depbuf2 == null) { upac_db_unlock(db_lock_fd); return(0 - 1); }
            Package* deppkg = depbuf2;
            if (upac_load_package_pref(dep_path*adr, deppkg) < 0) {
                print_string("[upac] Failed to load dependency ");
                print_string(tx_node_ptr(idx));
                print_char(10);
                upac_pkg_free(depbuf2);
                upac_db_unlock(db_lock_fd);
                return(0 - 1);
            }
            if (upac_install_single_package(deppkg, "/") != 0) {
                upac_pkg_free(depbuf2);
                upac_db_unlock(db_lock_fd);
                return(0 - 1);
            }
            upac_pkg_free(depbuf2);
        }
        i = i + 1;
    }

    upac_db_unlock(db_lock_fd);
    return(0);
}

export fn upac_install_repo(u8* pkg_path) -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] Must be run as root to install packages\n");
        return(0 - 1);
    }
    Package* pkg = upac_pkg_scratch();
    if (upac_load_package_pref(pkg_path, pkg) < 0) { return(0 - 1); }
    return(upac_install_package(pkg, "/"));
}

export fn upac_install_local(u8* pkg_name) -> i64 {
    u64 uid = sys_getuid();
    if (uid != 0) {
        print_string("[upac] Must be run as root to install packages\n");
        return(0 - 1);
    }
    u8 path[1024];
    upac_path_join2(path*adr, 1024, "/etc/upac/local", pkg_name);
    u64 pl = strlen(path*adr);
    if (pl + 6 < 1024) {
        path[pl] = 46; path[pl+1] = 98; path[pl+2] = 117; path[pl+3] = 105; path[pl+4] = 108; path[pl+5] = 100; path[pl+6] = 0;
    }
    if (upac_file_exists(path*adr) == 0) {
        print_string("[upac] Local package not found: ");
        print_string(pkg_name);
        print_char(10);
        return(0 - 1);
    }
    Package* pkg = upac_pkg_scratch();
    if (upac_parse_build_file(path*adr, pkg) != 0) { return(0 - 1); }
    return(upac_install_package(pkg, "/"));
}

export fn upac_list() -> i64 {
    upac_db_init();
    i64 count = upac_db_count();
    if (count <= 0) {
        print_string("[upac] No packages installed\n");
        return(0);
    }
    print_string("Installed packages (");
    upac_print_u64((u64)count);
    print_string("):\n");
    i64 i = 0;
    while (i < count) {
        InstalledPackage pkg;
        if (upac_db_get(i, pkg*adr) == 0) {
            print_string("  ");
            print_string(pkg.name*adr);
            print_char(45);
            print_string(pkg.ver*adr);
            print_string("-r");
            upac_print_u64((u64)pkg.revision);
            print_char(10);
        }
        i = i + 1;
    }
    return(0);
}
