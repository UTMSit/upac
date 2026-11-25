sc.true

export fn sys_rename(u8* oldpath, u8* newpath) -> u64 {
    return(syscall2(82, oldpath, newpath));
}

export fn sys_symlink(u8* target, u8* linkpath) -> u64 {
    return(syscall2(88, target, linkpath));
}

export fn sys_access(u8* path, u64 mode) -> u64 {
    return(syscall2(21, path, mode));
}

export fn sys_chdir(u8* path) -> u64 {
    return(syscall1(80, path));
}

export fn sys_getcwd(u8* buf, u64 size) -> u64 {
    return(syscall2(79, buf, size));
}

export fn sys_fsync(u64 fd) -> u64 {
    return(syscall1(74, fd));
}

export fn sys_flock(u64 fd, u64 operation) -> u64 {
    return(syscall2(73, fd, operation));
}

export fn sys_mkdirat(u64 dirfd, u8* path, u64 mode) -> u64 {
    return(syscall3(258, dirfd, path, mode));
}

export fn sys_openat(u64 dirfd, u8* path, u64 flags, u64 mode) -> u64 {
    return(syscall4(257, dirfd, path, flags, mode));
}

export fn sys_umask(u64 mask) -> u64 {
    return(syscall1(95, mask));
}

export fn sys_setsockopt(u64 fd, u64 level, u64 optname, u8* val, u64 len) -> u64 {
    return(syscall5(366, fd, level, optname, val, len));
}

// Explicit newfstatat wrappers with AT_FDCWD. UTMS7 can provide the same
// semantics here if its syscall ABI differs. (libw's sys_stat/sys_lstat work
// fine; the earlier upac bug was passing `*adr` of an already-heap pointer.)
export fn upac_sys_stat(u8* path, u8* st) -> u64 {
    return(sys_newfstatat(18446744073709551516, path, st, 0));
}

export fn upac_sys_lstat(u8* path, u8* st) -> u64 {
    return(sys_newfstatat(18446744073709551516, path, st, 256));
}
