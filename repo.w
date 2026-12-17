sc.true

#import <syscall>
#import <string>
#import <io>
#import <mem>
#import <unistd>
#import "sysx"
#import "util"
#import "upac"
#import "build"

sect.binstate
    i64 binary_mode = 0;
    i64 no_deps = 0;
    u8 url_base[1024];
EOS

export fn upac_set_no_deps(i64 v) {
    binstate:no_deps = v;
}

export fn upac_no_deps_on() -> i64 {
    return(binstate:no_deps);
}

export fn upac_set_binary_mode(i64 v) {
    binstate:binary_mode = v;
}

export fn upac_binary_mode_on() -> i64 {
    return(binstate:binary_mode);
}

export fn upac_set_bin_url(u8* v) {
    if (v == null || v[0] == 0) { return; }
    upac_copy_string(binstate:url_base*adr, 1024, v);
    u64 l = strlen(binstate:url_base*adr);
    while (l > 0 && binstate:url_base[l - 1] == 47) {
        l = l - 1;
        binstate:url_base[l] = 0;
    }
}

export fn upac_update_db_bin() -> i64 {
    upac_mkdir_p("/var/cache/upac");
    upac_mkdir_p("/var/cache/upac/binrepo");

    u8 git_check[2048];
    upac_copy_string(git_check*adr, 2048, "git -C '/var/cache/upac/binrepo' rev-parse --git-dir >/dev/null 2>&1");
    i64 rc = process_exec_shell_wait(git_check*adr);
    if (rc != 0) {
        print_string("[upac] Corrupted/missing binary repo cache, recloning...\n");
        upac_run_cmd("rm -rf '/var/cache/upac/binrepo'");
        upac_mkdir_p("/var/cache/upac/binrepo");
    }

    i64 r = upac_run_cmd("git clone --depth 1 'https://github.com/UTMSit/gitupacrep-bin' '/var/cache/upac/binrepo' 2>/dev/null || git -C '/var/cache/upac/binrepo' pull");
    if (r != 0) {
        print_string("[upac] Failed to update binary repository\n");
        return(0 - 1);
    }
    print_string("[upac] Binary repository updated\n");
    return(0);
}

export fn upac_ensure_binrepo() -> i64 {
    if (upac_is_dir("/var/cache/upac/binrepo") == 1) { return(0); }
    if (upac_update_db_bin() != 0) { return(0 - 1); }
    if (upac_is_dir("/var/cache/upac/binrepo") == 1) { return(0); }
    return(0 - 1);
}

export fn upac_update_db() -> i64 {
    upac_mkdir_p("/var/cache/upac");
    upac_mkdir_p("/var/cache/upac/repo");

    u8 git_check[2048];
    upac_copy_string(git_check*adr, 2048, "git -C '/var/cache/upac/repo' rev-parse --git-dir >/dev/null 2>&1");
    i64 rc = process_exec_shell_wait(git_check*adr);
    if (rc != 0) {
        print_string("[upac] Corrupted/missing repo cache, recloning...\n");
        upac_run_cmd("rm -rf '/var/cache/upac/repo'");
        upac_mkdir_p("/var/cache/upac/repo");
    }

    i64 r = upac_run_cmd("git clone --depth 1 'https://github.com/UTMSit/gitupacrep' '/var/cache/upac/repo' 2>/dev/null || git -C '/var/cache/upac/repo' pull");
    if (r != 0) {
        print_string("[upac] Failed to update repository\n");
        return(0 - 1);
    }
    print_string("[upac] Repository updated\n");
    return(0);
}

export fn upac_find_build_file(u8* repo_dir, u8* pkg_path, u8* out, u64 out_size) -> i64 {
upac_path_join2(out, out_size, repo_dir, pkg_path);
    u64 len = strlen(out);
    if (len + 6 < out_size) {
        out[len] = 46; out[len+1] = 98; out[len+2] = 117; out[len+3] = 105; out[len+4] = 108; out[len+5] = 100; out[len+6] = 0;
    }
if (upac_file_exists(out) == 1) {
        if (upac_is_dir(out) == 0) {return(0); }
    }

    upac_path_join2(out, out_size, repo_dir, pkg_path);
if (upac_file_exists(out) == 1) {
        if (upac_is_dir(out) == 0) { return(0); }
    }

    out[0] = 0;
    return(0 - 1);
}

fn upac_find_pkg_by_name_exact(u8* repo_dir, u8* name, u8* out, u64 out_size) -> i64 {
    i64 fd = sys_open(repo_dir, 0, 0);
    if (syscall_error((u64)fd) == 1) { return(0 - 1); }
    u8* buf = malloc(4096);
    if (buf == null) { sys_close((u64)fd); return(0 - 1); }
    i64 found = 0 - 1;
    i64 running = 1;
    while (running == 1 && found != 0) {
        i64 n = sys_getdents64((u64)fd, buf, 4096);
        if (n <= 0) { running = 0; }
        else {
            i64 bpos = 0;
            while (bpos < n && found != 0) {
                u8* base = buf + bpos;
                u16* reclen_ptr = (u16*)(base + 16);
                u16 reclen = reclen_ptr[0];
                u8 dtype = base[18];
                u8* dname = base + 19;
                if (dtype == 4 && dname[0] != 46) {
                    u8* bf = malloc(1024);
                    if (bf != null) {
                        upac_copy_string(bf, 1024, repo_dir);
                        u64 bl = strlen(bf);
                        if (bl + 1 < 1024) { bf[bl] = 47; bf[bl+1] = 0; bl = bl + 1; }
                        u64 k = 0;
                        while (dname[k] != 0 && bl + 1 < 1024) { bf[bl] = dname[k]; bl = bl + 1; k = k + 1; }
                        if (bl + 1 < 1024) { bf[bl] = 47; bf[bl+1] = 0; bl = bl + 1; }
                        k = 0;
                        while (name[k] != 0 && bl + 1 < 1024) { bf[bl] = name[k]; bl = bl + 1; k = k + 1; }
                        if (bl + 6 < 1024) { bf[bl]=46; bf[bl+1]=98; bf[bl+2]=117; bf[bl+3]=105; bf[bl+4]=108; bf[bl+5]=100; bf[bl+6]=0; }
                        if (upac_file_exists(bf) == 1 && upac_is_dir(bf) == 0) {
                            u64 dl = strlen(dname);
                            u64 nl = strlen(name);
                            if (dl + 1 + nl + 1 < out_size) {
                                upac_copy_string(out, out_size, dname);
                                u64 ol = strlen(out);
                                out[ol] = 47; ol = ol + 1;
                                upac_copy_string(out + ol, out_size - ol, name);
                            }
                            found = 0;
                        }
                        mfree(bf);
                    }
                }
                bpos = bpos + (i64)reclen;
            }
        }
    }
    mfree(buf);
    sys_close((u64)fd);
    return(found);
}

export fn upac_find_pkg_by_name(u8* repo_dir, u8* name, u8* out, u64 out_size) -> i64 {
    if (upac_find_pkg_by_name_exact(repo_dir, name, out, out_size) == 0) { return(0); }
    u8* alt = malloc(512);
    if (alt == null) { return(0 - 1); }
    // try lib<name>
    upac_copy_string(alt, 512, "lib");
    u64 al = 3;
    u64 k = 0;
    while (name[k] != 0 && al + 1 < 512) { alt[al] = name[k]; al = al + 1; k = k + 1; }
    alt[al] = 0;
    if (upac_find_pkg_by_name_exact(repo_dir, alt, out, out_size) == 0) { mfree(alt); return(0); }
    // try <name>-devel
    upac_copy_string(alt, 512, name);
    al = strlen(alt);
    u8* suf = "-devel";
    k = 0; while (suf[k] != 0 && al + 1 < 512) { alt[al] = suf[k]; al = al + 1; k = k + 1; }
    alt[al] = 0;
    if (upac_find_pkg_by_name_exact(repo_dir, alt, out, out_size) == 0) { mfree(alt); return(0); }
    mfree(alt);
    return(0 - 1);
}

export fn upac_load_repo_package(u8* pkg_path, Package* pkg) -> i64 {
    u8* git_dir = malloc(1024);
    u8* build_file = malloc(1024);
    if (git_dir == null || build_file == null) {
        if (git_dir != null) { mfree(git_dir); }
        if (build_file != null) { mfree(build_file); }
        return(0 - 1);
    }
    upac_copy_string(git_dir, 1024, "/var/cache/upac/repo/.git");
    if (upac_file_exists(git_dir) == 0) {
        print_string("[upac] Repository not cached, updating...\n");
        upac_run_cmd("rm -rf '/var/cache/upac/repo'");
        if (upac_update_db() != 0) { mfree(git_dir); mfree(build_file); return(0 - 1); }
    }
    build_file[0] = 0;
    if (upac_find_build_file("/var/cache/upac/repo", pkg_path, build_file, 1024) != 0) {
        u8* base = pkg_path;
        u64 pi = 0;
        while (pkg_path[pi] != 0) { if (pkg_path[pi] == 47) { base = pkg_path + pi + 1; } pi = pi + 1; }
        u8* rel = malloc(1024);
        if (rel == null || upac_find_pkg_by_name("/var/cache/upac/repo", base, rel, 1024) != 0) {
            if (rel != null) { mfree(rel); }
            print_string("[upac] Package not found in repository: ");
            print_string(pkg_path);
            print_char(10);
            mfree(git_dir); mfree(build_file);
            return(0 - 1);
        }
        if (upac_find_build_file("/var/cache/upac/repo", rel, build_file, 1024) != 0) {
            mfree(rel);
            print_string("[upac] Package not found in repository: ");
            print_string(pkg_path);
            print_char(10);
            mfree(git_dir); mfree(build_file);
            return(0 - 1);
        }
        mfree(rel);
    }
    i64 r = upac_parse_build_file(build_file, pkg);
    mfree(git_dir); mfree(build_file);
    return(r);
}

export fn upac_tolower(u8 c) -> u8 {
    if (c >= 65 && c <= 90) {
        return(c + 32);
    }
    return(c);
}

export fn upac_strcasestr_simple(u8* hay, u8* needle) -> i64 {
    if (needle[0] == 0) { return(1); }
    u64 i = 0;
    while (hay[i] != 0) {
        u64 j = 0;
        u64 ok = 1;
        while (needle[j] != 0) {
            u8 hc = hay[i + j];
            if (hc == 0) { return(0); }
            if (upac_tolower(hc) != upac_tolower(needle[j])) {
                ok = 0;
                break;
            }
            j = j + 1;
        }
        if (ok == 1) { return(1); }
        i = i + 1;
    }
    return(0);
}

export fn upac_levenshtein(u8* s1, u8* s2) -> i64 {
    u64 len1 = strlen(s1);
    u64 len2 = strlen(s2);
    if (len1 > 64) { len1 = 64; }
    if (len2 > 64) { len2 = 64; }

    u16 v0[65];
    u16 v1[65];
    u64 i = 0;
    while (i <= len2) { v0[i] = (u16)i; i = i + 1; }

    i = 0;
    while (i < len1) {
        v1[0] = (u16)(i + 1);
        u8 c1 = upac_tolower(s1[i]);
        u64 j = 0;
        while (j < len2) {
            u64 cost = 0;
            if (c1 != upac_tolower(s2[j])) { cost = 1; }
            u16 del = v1[j] + 1;
            u16 ins = v0[j + 1] + 1;
            u16 sub = v0[j] + (u16)cost;
            u16 min = del;
            if (ins < min) { min = ins; }
            if (sub < min) { min = sub; }
            v1[j + 1] = min;
            j = j + 1;
        }
        j = 0;
        while (j <= len2) { v0[j] = v1[j]; j = j + 1; }
        i = i + 1;
    }
    return((i64)v0[len2]);
}

export fn upac_search_repo(u8* query) -> i64 {
    if (upac_file_exists("/var/cache/upac/repo") == 0) {
        if (upac_update_db() != 0) { return(0 - 1); }
    }

    print_string("[upac] Searching repository for '");
    print_string(query);
    print_string("':\n");

    DIR* repo_dir = opendir("/var/cache/upac/repo");
    if (repo_dir == null) {
        print_string("[upac] Cannot open repository directory\n");
        return(0 - 1);
    }
    u64 found = 0;
    u8* cat_name = readdir(repo_dir);
    while (cat_name != null) {
        if (cat_name[0] != 46) {
            u8 cat_path[1024];
            upac_path_join2(cat_path*adr, 1024, "/var/cache/upac/repo", cat_name);
            if (upac_is_dir(cat_path*adr) == 1) {
                DIR* pkg_dir = opendir(cat_path*adr);
                if (pkg_dir != null) {
                    u8* pkg_entry = readdir(pkg_dir);
                    while (pkg_entry != null) {
                        if (upac_ends_with(pkg_entry, ".build") == 1) {
                            u8 pkg_name[256];
                            u64 len = strlen(pkg_entry);
                            u64 nlen = len - 6;
                            if (nlen > 255) { nlen = 255; }
                            u64 i = 0;
                            while (i < nlen) { pkg_name[i] = pkg_entry[i]; i = i + 1; }
                            pkg_name[i] = 0;
                            i64 dist = upac_levenshtein(query, pkg_name*adr);
                            i64 max_dist = 1;
                            if (strlen(query) > 3) { max_dist = 2; }
                            i64 hit = 0;
                            if (dist <= max_dist) { hit = 1; }
                            if (hit == 0) {
                                if (upac_strcasestr_simple(pkg_name*adr, query) == 1) { hit = 1; }
                            }
                            if (hit == 0) {
                                // Also match full category/package queries
                                // such as "app-misc/tree": the install form
                                // accepts them, so search must as well.
                                u8 candidate[512];
                                upac_path_join2(candidate*adr, 512, cat_name, pkg_name*adr);
                                if (upac_strcasestr_simple(candidate*adr, query) == 1) { hit = 1; }
                            }
                            if (hit == 1) {
                                print_string("  ");
                                print_string(cat_name);
                                print_char(47);
                                print_string(pkg_name*adr);
                                print_char(10);
                                found = 1;
                            }
                        }
                        pkg_entry = readdir(pkg_dir);
                    }
                    closedir(pkg_dir);
                }
            }
        }
        cat_name = readdir(repo_dir);
    }
    closedir(repo_dir);

    if (found == 0) {
        print_string("  (no matches)\n");
    }
    return(0);
}

// Resolve a package spec (category/name or bare name) to a
// category/name path inside the binary repo. Returns 0 on hit.
export fn upac_bin_find_rel(u8* pkg_path, u8* out, u64 out_size) -> i64 {
    if (upac_is_dir("/var/cache/upac/binrepo") == 0) { return(0 - 1); }
    u64 i = 0;
    i64 has_slash = 0;
    while (pkg_path[i] != 0) {
        if (pkg_path[i] == 47) { has_slash = 1; }
        i = i + 1;
    }
    u8* bf = malloc(1024);
    if (bf == null) { return(0 - 1); }
    if (has_slash == 1) {
        upac_copy_string(out, out_size, pkg_path);
    } else {
        if (upac_find_pkg_by_name("/var/cache/upac/binrepo", pkg_path, out, out_size) != 0) {
            mfree(bf);
            return(0 - 1);
        }
    }
    if (upac_find_build_file("/var/cache/upac/binrepo", out, bf, 1024) != 0) {
        mfree(bf);
        return(0 - 1);
    }
    mfree(bf);
    return(0);
}

// Load a package for install: in binary mode prefer the binary
// repo recipe (same NAME/VERSION/REVISION/DEPENDS shape as the
// source recipe; the tarball is fetched by convention), falling
// back to the source recipe. Returns 1 if a binary recipe was
// loaded, 0 if a source recipe was loaded, -1 on failure.
export fn upac_load_package_pref(u8* pkg_path, Package* pkg) -> i64 {
    if (binstate:binary_mode == 1) {
        if (upac_ensure_binrepo() == 0) {
            u8 rel[512];
            if (upac_bin_find_rel(pkg_path, rel*adr, 512) == 0) {
                u8 bf[1024];
                if (upac_find_build_file("/var/cache/upac/binrepo", rel*adr, bf*adr, 1024) == 0) {
                    if (upac_parse_build_file(bf*adr, pkg) == 0) {
                        return(1);
                    }
                    print_string("[upac] Warning: cannot parse binary recipe, falling back to source\n");
                }
            }
        }
    }
    if (upac_load_repo_package(pkg_path, pkg) != 0) { return(0 - 1); }
    return(0);
}

// Check whether a binary package exists for an already-loaded
// package (matched by name+version+revision). On a hit, writes
// the binary repo category/name path to out_rel and returns 0.
export fn upac_bin_recipe_for(Package* pkg, u8* out_rel, u64 out_size) -> i64 {
    if (binstate:binary_mode != 1) { return(0 - 1); }
    if (upac_is_dir("/var/cache/upac/binrepo") == 0) { return(0 - 1); }
    u8 rel[512];
    if (upac_bin_find_rel(pkg->name*adr, rel*adr, 512) != 0) { return(0 - 1); }
    u8 bf[1024];
    if (upac_find_build_file("/var/cache/upac/binrepo", rel*adr, bf*adr, 1024) != 0) { return(0 - 1); }
    Package* binpkg = upac_pkg_scratch();
    if (binpkg == null) { return(0 - 1); }
    if (upac_parse_build_file(bf*adr, binpkg) != 0) { return(0 - 1); }
    if (strcmp(binpkg->name*adr, pkg->name*adr) != 0) { return(0 - 1); }
    if (strcmp(binpkg->ver*adr, pkg->ver*adr) != 0) { return(0 - 1); }
    if (binpkg->revision != pkg->revision) { return(0 - 1); }
    upac_copy_string(out_rel, out_size, rel*adr);
    return(0);
}

// Build the download URL for a binary package:
//   <base>/<category>/<name>-<version>-r<revision>.tar.xz
export fn upac_bin_tarball_url(u8* rel, Package* pkg, u8* out, u64 out_size) {
    out[0] = 0;
    u8* base = binstate:url_base*adr;
    if (base[0] == 0) {
        base = "https://raw.githubusercontent.com/UTMSit/gitupacrep-bin/main";
    }
    upac_copy_string(out, out_size, base);
    u64 l = strlen(out);
    // category part of rel (before the last '/')
    u64 i = 0;
    u64 last = 99999;
    while (rel[i] != 0) {
        if (rel[i] == 47) { last = i; }
        i = i + 1;
    }
    if (last != 99999) {
        if (l + 1 < out_size) { out[l] = 47; l = l + 1; }
        u64 k = 0;
        while (k <= last && l + 1 < out_size) { out[l] = rel[k]; l = l + 1; k = k + 1; }
        out[l] = 0;
    } else {
        if (l + 1 < out_size) { out[l] = 47; l = l + 1; out[l] = 0; }
    }
    k = 0;
    while (pkg->name[k] != 0 && l + 1 < out_size) { out[l] = pkg->name[k]; l = l + 1; k = k + 1; }
    out[l] = 45; l = l + 1;
    k = 0;
    while (pkg->ver[k] != 0 && l + 1 < out_size) { out[l] = pkg->ver[k]; l = l + 1; k = k + 1; }
    u8* suf = "-r";
    k = 0;
    while (suf[k] != 0 && l + 1 < out_size) { out[l] = suf[k]; l = l + 1; k = k + 1; }
    u8 revbuf[32];
    u8* revstr = itoa(pkg->revision, revbuf*adr);
    k = 0;
    while (revstr[k] != 0 && l + 1 < out_size) { out[l] = revstr[k]; l = l + 1; k = k + 1; }
    u8* ext = ".tar.xz";
    k = 0;
    while (ext[k] != 0 && l + 1 < out_size) { out[l] = ext[k]; l = l + 1; k = k + 1; }
    out[l] = 0;
}
