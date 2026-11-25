sc.true

#import <syscall>
#import <string>
#import <io>
#import <mem>
#import <unistd>
#import "sysx"
#import "util"
#import "archive"

fn le16(u8* p) -> u64 {
    return((u64)p[0] | ((u64)p[1] << 8));
}
fn le32(u8* p) -> u64 {
    return((u64)p[0] | ((u64)p[1] << 8) | ((u64)p[2] << 16) | ((u64)p[3] << 24));
}

fn write_all_fd(i64 fd, u8* buf, u64 len) -> i64 {
    u64 off = 0;
    while (off < len) {
        i64 w = sys_write((u64)fd, buf + off, len - off);
        if (syscall_error((u64)w) == 1 || w <= 0) { return(0 - 1); }
        off = off + (u64)w;
    }
    return(0);
}

fn mkdirs_for_file(u8* path) {
    u8* tmp = malloc(1024);
    if (tmp == null) { return; }
    upac_copy_string(tmp, 1024, path);
    u64 len = strlen(tmp);
    i64 i = (i64)len - 1;
    while (i >= 0) {
        if (tmp[i] == 47) { tmp[i] = 0; break; }
        i = i - 1;
    }
    if (tmp[0] != 0) { upac_mkdir_p(tmp); }
    mfree(tmp);
}

fn is_safe_path(u8* name) -> i64 {
    if (name == null || name[0] == 0) { return(0); }
    if (name[0] == 47) { return(0); }
    u64 i = 0;
    while (name[i] != 0) {
        if (name[i] == 46 && name[i+1] == 46) { return(0); }
        if (name[i] == 92) { return(0); }
        i = i + 1;
    }
    return(1);
}

fn join_dest(u8* out, u64 outsz, u8* dest, u8* name) {
    upac_path_join2(out, outsz, dest, name);
}

export fn upac_extract_tar(u8* archive_path, u8* dest_dir) -> i64 {
    i64 fd = sys_open(archive_path, 0, 0);
    if (syscall_error((u64)fd) == 1) { return(0 - 1); }
    u8* hdr = malloc(512);
    u8* buf = malloc(8192);
    u8* outpath = malloc(1024);
    u8* namebuf = malloc(256);
    if (hdr == null || buf == null || outpath == null || namebuf == null) {
        if(hdr) mfree(hdr); if(buf) mfree(buf); if(outpath) mfree(outpath); if(namebuf) mfree(namebuf);
        sys_close((u64)fd); return(0 - 1);
    }
    i64 rc = 0;
    i64 running = 1;
    i64 zero_blocks = 0;
    while (running == 1) {
        i64 n = sys_read((u64)fd, hdr, 512);
        if (n <= 0) { running = 0; }
        else if (n < 512) { rc = 0 - 1; running = 0; }
        else {
            u64 allzero = 1;
            u64 zi = 0;
            while (zi < 512) { if (hdr[zi] != 0) { allzero = 0; } zi = zi + 1; }
            if (allzero == 1) { zero_blocks = zero_blocks + 1; if (zero_blocks >= 2) { running = 0; } }
            else {
                zero_blocks = 0;
                // name
                u64 ni = 0;
                while (ni < 100 && hdr[ni] != 0) { namebuf[ni] = hdr[ni]; ni = ni + 1; }
                namebuf[ni] = 0;
                // size (octal at 124, 12 bytes)
                u64 size = 0;
                u64 oi = 124;
                while (oi < 136) {
                    u8 c = hdr[oi];
                    if (c >= 48 && c <= 55) { size = (size * 8) + (u64)(c - 48); }
                    oi = oi + 1;
                }
                u8 typeflag = hdr[156];
                if (typeflag == 0) { typeflag = 48; } // '0'
                if (is_safe_path(namebuf) == 1) {
                    join_dest(outpath, 1024, dest_dir, namebuf);
                    if (typeflag == 53) { // '5' dir
                        upac_mkdir_p(outpath);
                    } else if (typeflag == 50) { // '2' symlink
                        u8 target[256];
                        u8* tp = hdr + 157;
                        u64 tlen = 0;
                        while (tlen < 255 && tp[tlen] != 0) { target[tlen] = tp[tlen]; tlen = tlen + 1; }
                        target[tlen] = 0;
                        if (target[0] != 0) {
                            mkdirs_for_file(outpath);
                            u8 dst_st[144];
                            if (syscall_error(upac_sys_lstat(outpath, dst_st*adr)) == 0) {
                                sys_unlink(outpath);
                            }
                            if (syscall_error(sys_symlink(target*adr, outpath)) == 1) {
                                rc = 0 - 1;
                            }
                        }
                    } else if (typeflag == 48) { // '0' file
                        mkdirs_for_file(outpath);
                        i64 ofd = sys_open(outpath, 577, 420);
                        if (syscall_error((u64)ofd) == 1) { rc = 0 - 1; running = 0; }
                        else {
                            u64 left = size;
                            while (left > 0 && running == 1) {
                                u64 chunk = left;
                                if (chunk > 8192) { chunk = 8192; }
                                i64 r = sys_read((u64)fd, buf, chunk);
                                if (r <= 0) { rc = 0 - 1; running = 0; }
                                else {
                                    if (write_all_fd(ofd, buf, (u64)r) != 0) { rc = 0 - 1; running = 0; }
                                    left = left - (u64)r;
                                }
                            }
                            sys_close((u64)ofd);
                        }
                        u64 pad = (512 - (size % 512)) % 512;
                        while (pad > 0) {
                            u64 pc = pad; if (pc > 8192) { pc = 8192; }
                            i64 pr = sys_read((u64)fd, buf, pc);
                            if (pr <= 0) { pad = 0; } else { pad = pad - (u64)pr; }
                        }
                    } else {
                        u64 skip = size + ((512 - (size % 512)) % 512);
                        while (skip > 0) {
                            u64 sc = skip; if (sc > 8192) { sc = 8192; }
                            i64 sr = sys_read((u64)fd, buf, sc);
                            if (sr <= 0) { skip = 0; } else { skip = skip - (u64)sr; }
                        }
                    }
                } else {
                    u64 skip = size + ((512 - (size % 512)) % 512);
                    while (skip > 0) {
                        u64 sc = skip; if (sc > 8192) { sc = 8192; }
                        i64 sr = sys_read((u64)fd, buf, sc);
                        if (sr <= 0) { skip = 0; } else { skip = skip - (u64)sr; }
                    }
                }
            }
        }
    }
    mfree(hdr); mfree(buf); mfree(outpath); mfree(namebuf);
    sys_close((u64)fd);
    return(rc);
}

export fn upac_extract_zip(u8* archive_path, u8* dest_dir) -> i64 {
    i64 fd = sys_open(archive_path, 0, 0);
    if (syscall_error((u64)fd) == 1) { return(0 - 1); }
    u8* hdr = malloc(30);
    u8* name = malloc(1024);
    u8* extra = malloc(4096);
    u8* buf = malloc(8192);
    u8* outpath = malloc(1024);
    if (hdr == null || name == null || extra == null || buf == null || outpath == null) {
        if(hdr)mfree(hdr); if(name)mfree(name); if(extra)mfree(extra); if(buf)mfree(buf); if(outpath)mfree(outpath);
        sys_close((u64)fd); return(0 - 1);
    }
    i64 rc = 0;
    i64 running = 1;
    while (running == 1) {
        i64 n = sys_read((u64)fd, hdr, 4);
        if (n <= 0) { running = 0; }
        else if (n < 4) { running = 0; }
        else {
            u64 sig = le32(hdr);
            if (sig == 0x02014b50 || sig == 0x06054b50) { running = 0; }
            else if (sig != 0x04034b50) { rc = 0 - 1; running = 0; }
            else {
                i64 n2 = sys_read((u64)fd, hdr + 4, 26);
                if (n2 < 26) { rc = 0 - 1; running = 0; }
                else {
                    u64 method = le16(hdr + 8);
                    u64 csize = le32(hdr + 18);
                    u64 usize = le32(hdr + 22);
                    u64 nlen = le16(hdr + 26);
                    u64 xlen = le16(hdr + 28);
                    if (nlen >= 1024) { rc = 0 - 1; running = 0; }
                    else {
                        i64 nr = sys_read((u64)fd, name, nlen);
                        if (nr < (i64)nlen) { rc = 0 - 1; running = 0; }
                        else {
                            name[nlen] = 0;
                            // skip extra
                            u64 xleft = xlen;
                            while (xleft > 0) {
                                u64 xc = xleft; if (xc > 4096) { xc = 4096; }
                                i64 xr = sys_read((u64)fd, extra, xc);
                                if (xr <= 0) { xleft = 0; rc = 0 - 1; running = 0; }
                                else { xleft = xleft - (u64)xr; }
                            }
                            if (running == 1) {
                                u64 is_dir = 0;
                                if (nlen > 0 && name[nlen - 1] == 47) { is_dir = 1; }
                                if (is_safe_path(name) == 1) {
                                    join_dest(outpath, 1024, dest_dir, name);
                                    if (is_dir == 1) {
                                        upac_mkdir_p(outpath);
                                    } else if (method == 0) {
                                        mkdirs_for_file(outpath);
                                        i64 ofd = sys_open(outpath, 577, 420);
                                        if (syscall_error((u64)ofd) == 1) { rc = 0 - 1; running = 0; }
                                        else {
                                            u64 left = csize;
                                            while (left > 0 && running == 1) {
                                                u64 chunk = left; if (chunk > 8192) { chunk = 8192; }
                                                i64 r = sys_read((u64)fd, buf, chunk);
                                                if (r <= 0) { rc = 0 - 1; running = 0; }
                                                else { if (write_all_fd(ofd, buf, (u64)r) != 0) { rc = 0 - 1; running = 0; } left = left - (u64)r; }
                                            }
                                            sys_close((u64)ofd);
                                        }
                                    } else {
                                        // unsupported compression, skip
                                        u64 left = csize;
                                        while (left > 0) {
                                            u64 chunk = left; if (chunk > 8192) { chunk = 8192; }
                                            i64 r = sys_read((u64)fd, buf, chunk);
                                            if (r <= 0) { left = 0; } else { left = left - (u64)r; }
                                        }
                                        rc = 0 - 2; // signal unsupported
                                        running = 0;
                                    }
                                } else {
                                    // unsafe path: skip data
                                    u64 left = csize;
                                    while (left > 0) {
                                        u64 chunk = left; if (chunk > 8192) { chunk = 8192; }
                                        i64 r = sys_read((u64)fd, buf, chunk);
                                        if (r <= 0) { left = 0; } else { left = left - (u64)r; }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    mfree(hdr); mfree(name); mfree(extra); mfree(buf); mfree(outpath);
    sys_close((u64)fd);
    return(rc);
}

export fn upac_extract_archive(u8* archive_path, u8* dest_dir) -> i64 {
    u64 len = strlen(archive_path);
    // zip
    if (len > 4 && archive_path[len-4]==46 && archive_path[len-3]==122 && archive_path[len-2]==105 && archive_path[len-1]==112) {
        i64 zr = upac_extract_zip(archive_path, dest_dir);
        if (zr == 0) { return(0); }
        if (zr == 0 - 2) {
            print_string("[upac] zip compression not supported natively, falling back to unzip\n");
        } else {
            return(zr);
        }
        // fallback
        u8* cmd = malloc(4096);
        if (cmd == null) { return(0 - 1); }
        upac_copy_string(cmd, 4096, "unzip -q -o '");
        u64 cl = strlen(cmd);
        u64 k = 0; while (archive_path[k] != 0 && cl+1<4096) { cmd[cl]=archive_path[k]; cl = cl + 1; k = k + 1; }
        cmd[cl]=39; cl = cl + 1; u8* mid=" -d '"; k=0; while(mid[k]!=0&&cl+1<4096){cmd[cl]=mid[k];cl = cl + 1;k = k + 1;}
        k=0; while(dest_dir[k]!=0&&cl+2<4096){cmd[cl]=dest_dir[k];cl = cl + 1;k = k + 1;}
        cmd[cl]=39; cl = cl + 1; cmd[cl]=0;
        i64 rc = upac_run_cmd(cmd);
        mfree(cmd);
        return(rc);
    }
    // tar
    if (len > 4 && archive_path[len-4]==46 && archive_path[len-3]==116 && archive_path[len-2]==97 && archive_path[len-1]==114) {
        return(upac_extract_tar(archive_path, dest_dir));
    }
    // tar.gz/tgz/tar.xz/tar.bz2 - fallback to system tools
    u8* cmd = malloc(4096);
    if (cmd == null) { return(0 - 1); }
    u64 cl = 0;
    cmd[0] = 0;
    u8* prefix = null;
    if (upac_contains(archive_path, ".tar.gz") == 1 || upac_contains(archive_path, ".tgz") == 1) {
        prefix = "tar -xzf '";
    } else if (upac_contains(archive_path, ".tar.xz") == 1) {
        prefix = "tar -xJf '";
    } else if (upac_contains(archive_path, ".tar.bz2") == 1 || upac_contains(archive_path, ".tbz2") == 1) {
        prefix = "tar -xjf '";
    } else if (upac_contains(archive_path, ".zip") == 1) {
        prefix = "unzip -q -o '";
    } else {
        mfree(cmd);
        print_string("[upac] Unknown archive format: ");
        print_string(archive_path);
        print_char(10);
        return(0 - 1);
    }
    upac_copy_string(cmd, 4096, prefix);
    cl = strlen(cmd);
    u64 k = 0;
    while (archive_path[k] != 0 && cl + 1 < 4096) { cmd[cl] = archive_path[k]; cl = cl + 1; k = k + 1; }
    if (upac_contains(archive_path, ".zip") == 1) {
        cmd[cl]=39; cl=cl+1; cmd[cl]=32; cl=cl+1; cmd[cl]=45; cl=cl+1; cmd[cl]=100; cl=cl+1; cmd[cl]=32; cl=cl+1; cmd[cl]=39; cl=cl+1;
    } else {
        cmd[cl]=39; cl=cl+1; cmd[cl]=32; cl=cl+1; cmd[cl]=45; cl=cl+1; cmd[cl]=67; cl=cl+1; cmd[cl]=32; cl=cl+1; cmd[cl]=39; cl=cl+1;
    }
    k = 0;
    while (dest_dir[k] != 0 && cl + 2 < 4096) { cmd[cl] = dest_dir[k]; cl = cl + 1; k = k + 1; }
    cmd[cl] = 39; cl = cl + 1;
    cmd[cl] = 0;
    i64 rc = upac_run_cmd(cmd);
    mfree(cmd);
    return(rc);
}
