sc.true

#import <syscall>
#import <io>
#import <mem>
#import <string>
#import <unistd>
#import "sysx"
#import "util"

fn upac_copy_n(u8* dst, u8* src, u64 n) {
    u64 i = 0;
    while (i < n) { dst[i] = src[i]; i = i + 1; }
}

fn upac_find_char(u8* s, u8 c) -> u64 {
    u64 i = 0;
    while (s[i] != 0) {
        if (s[i] == c) { return(i); }
        i = i + 1;
    }
    return(0 - 1);
}

fn upac_resolve_host(u8* host, u8* ip4) -> i64 {
    u64 dot_count = 0;
    u64 hi = 0;
    while (host[hi] != 0) { if (host[hi] == 46) { dot_count = dot_count + 1; } hi = hi + 1; }
    if (dot_count == 3) {
        u64 part = 0;
        u64 idx = 0;
        u64 val = 0;
        u64 ci = 0;
        while (host[ci] != 0) {
            u8 c = host[ci];
            if (c == 46) {
                if (val > 255 || idx > 3) { return(0 - 1); }
                ip4[idx] = (u8)val;
                idx = idx + 1;
                val = 0;
            } else if (c >= 48 && c <= 57) {
                val = val * 10 + (u64)(c - 48);
            } else { return(0 - 1); }
            ci = ci + 1;
        }
        if (val > 255 || idx != 3) { return(0 - 1); }
        ip4[3] = (u8)val;
        return(0);
    }

    u8* q = malloc(512);
    u8* resp = malloc(4096);
    u8* dns = malloc(16);
    if (q == null || resp == null || dns == null) {
        if(q != null){mfree(q);} if(resp != null){mfree(resp);} if(dns != null){mfree(dns);}
        return(0 - 1);
    }
    dns[0] = 2; dns[1] = 0; dns[2] = 0; dns[3] = 53;
    dns[4] = 8; dns[5] = 8; dns[6] = 8; dns[7] = 8;
    dns[8] = 0; dns[9] = 0; dns[10] = 0; dns[11] = 0;
    dns[12] = 0; dns[13] = 0; dns[14] = 0; dns[15] = 0;

    q[0] = 18; q[1] = 52; q[2] = 1; q[3] = 0;
    q[4] = 0; q[5] = 1; q[6] = 0; q[7] = 0;
    q[8] = 0; q[9] = 0; q[10] = 0; q[11] = 0;

    u64 pos = 12;
    u64 start = 0;
    u64 i = 0;
    while (1) {
        u8 c = host[i];
        if (c == 46 || c == 0) {
            u64 len = i - start;
            if (len > 63 || pos + len + 2 >= 512) { mfree(q); mfree(resp); mfree(dns); return(0 - 1); }
            q[pos] = (u8)len;
            upac_copy_n(q + pos + 1, host + start, len);
            pos = pos + len + 1;
            start = i + 1;
            if (c == 0) { break; }
        }
        i = i + 1;
    }
    q[pos] = 0; pos = pos + 1;
    q[pos] = 0; q[pos + 1] = 1; q[pos + 2] = 0; q[pos + 3] = 1;
    pos = pos + 4;

    u64 fd = sys_socket(2, 2, 17);
    if (syscall_error(fd) == 1) { mfree(q); mfree(resp); mfree(dns); return(0 - 1); }
    u64 sent = sys_sendto(fd, q, pos, 0, dns, 16);
    if (syscall_error(sent) == 1) { sys_close(fd); mfree(q); mfree(resp); mfree(dns); return(0 - 1); }
    u64 alen = 16;
    i64 n = sys_recvfrom(fd, resp, 4096, 0, dns, alen*adr);
    sys_close(fd);
    mfree(q); mfree(dns);
    if (n <= 0) { mfree(resp); return(0 - 1); }

    u64 answers = (u64)resp[6] * 256 + (u64)resp[7];
    pos = 12;
    i = 0;
    while (i < 64) {
        u8 c = resp[pos];
        if (c == 0) { pos = pos + 1; break; }
        if ((c & 192) == 192) { pos = pos + 2; break; }
        pos = pos + (u64)c + 1;
        i = i + 1;
    }
    pos = pos + 4;
    i = 0;
    while (i < answers && pos + 10 < (u64)n) {
        u64 rtype = (u64)resp[pos] * 256 + (u64)resp[pos + 1];
        u64 rclass = (u64)resp[pos + 2] * 256 + (u64)resp[pos + 3];
        u64 rdlen = (u64)resp[pos + 8] * 256 + (u64)resp[pos + 9];
        if (rtype == 1 && rclass == 1 && rdlen == 4 && pos + 14 <= (u64)n) {
            upac_copy_n(ip4, resp + pos + 10, 4);
            mfree(resp);
            return(0);
        }
        pos = pos + 10 + rdlen;
        i = i + 1;
    }
    mfree(resp);
    return(0 - 1);
}

export fn upac_http_get(u8* url, u8* out_path) -> i64 {
    if (upac_starts_with(url, "http://") != 1) { return(0 - 1); }

    u8* host = malloc(512);
    u8* path = malloc(2048);
    u8* req = malloc(4096);
    u8* body = malloc(262144);
    if (host == null || path == null || req == null || body == null) {
        if(host != null){mfree(host);} if(path != null){mfree(path);}
        if(req != null){mfree(req);} if(body != null){mfree(body);}
        return(0 - 1);
    }

    u8* rest = url + 7;
    u64 slash = upac_find_char(rest, 47);
    u64 colon = upac_find_char(rest, 58);
    u64 hostlen = slash;
    u64 port = 80;
    if (colon != (0 - 1) && (slash == (0 - 1) || colon < slash)) {
        hostlen = colon;
        u64 p = colon + 1;
        u64 end = slash;
        if (end == (0 - 1)) { end = strlen(rest); }
        u64 pv = 0;
        while (p < end) { pv = pv * 10 + (u64)(rest[p] - 48); p = p + 1; }
        port = pv;
    }
    if (hostlen == 0 || hostlen >= 511) { mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }
    upac_copy_n(host, rest, hostlen);
    host[hostlen] = 0;
    if (slash == (0 - 1)) { upac_copy_string(path, 2048, "/"); }
    else { upac_copy_string(path, 2048, rest + slash); }

    u8 ip4[4];
    if (upac_resolve_host(host, ip4*adr) != 0) { mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }

    u8* sa = malloc(16);
    if (sa == null) { mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }
    sa[0] = 2; sa[1] = 0;
    sa[2] = (u8)((port >> 8) & 255); sa[3] = (u8)(port & 255);
    upac_copy_n(sa + 4, ip4*adr, 4);
    sa[8] = 0; sa[9] = 0; sa[10] = 0; sa[11] = 0;
    sa[12] = 0; sa[13] = 0; sa[14] = 0; sa[15] = 0;

    u64 fd = sys_socket(2, 1, 0);
    if (syscall_error(fd) == 1) { mfree(sa); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }
    if (syscall_error(sys_connect(fd, sa, 16)) == 1) {
        sys_close(fd); mfree(sa); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1);
    }
    mfree(sa);

    upac_copy_string(req, 4096, "GET ");
    u64 rl = strlen(req);
    u64 i = 0;
    while (path[i] != 0 && rl + 1 < 4096) { req[rl] = path[i]; rl = rl + 1; i = i + 1; }
    u8* h1 = " HTTP/1.1\r\nHost: ";
    i = 0; while (h1[i] != 0 && rl + 1 < 4096) { req[rl] = h1[i]; rl = rl + 1; i = i + 1; }
    i = 0; while (host[i] != 0 && rl + 1 < 4096) { req[rl] = host[i]; rl = rl + 1; i = i + 1; }
    u8* h2 = "\r\nUser-Agent: upac/1.0\r\nConnection: close\r\n\r\n";
    i = 0; while (h2[i] != 0 && rl + 1 < 4096) { req[rl] = h2[i]; rl = rl + 1; i = i + 1; }
    req[rl] = 0;

    u64 sent = 0;
    while (sent < rl) {
        u64 w = sys_sendto(fd, req + sent, rl - sent, 0, null, 0);
        if (syscall_error(w) == 1) { sys_close(fd); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }
        sent = sent + w;
    }

    // A stalled server must not hang upac forever.
    u8 tv[16];
    i64* tvp = (i64*)tv*adr;
    tvp[0] = 15;
    tvp[1] = 0;
    sys_setsockopt(fd, 1, 20, tv*adr, 16);

    u8* hdr = malloc(8192);
    if (hdr == null) { sys_close(fd); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }

    u64 hdr_len = 0;
    u64 hdr_end = 0;
    while (hdr_len < 8192) {
        u8 dummy_addr[16];
        u64 alen = 16;
        i64 hn = sys_recvfrom(fd, hdr + hdr_len, 8192 - hdr_len, 0, dummy_addr*adr, alen*adr);
        if (hn <= 0) { break; }
        hdr_len = hdr_len + (u64)hn;
        i = 0;
        while (i + 3 < hdr_len) {
            if (hdr[i] == 13 && hdr[i + 1] == 10 && hdr[i + 2] == 13 && hdr[i + 3] == 10) {
                hdr_end = i + 4;
                break;
            }
            i = i + 1;
        }
        if (hdr_end != 0) { break; }
    }
    if (hdr_end == 0 || hdr_len < 12 || hdr[9] != 50 || hdr[10] != 48 || hdr[11] != 48) {
        sys_close(fd); mfree(hdr); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1);
    }

    // Content-Length (case-sensitive, as emitted by common servers).
    u64 clen = 0;
    i64 have_len = 0;
    i = 0;
    while (i + 16 < hdr_end) {
        if (hdr[i] == 67 && hdr[i+1] == 111 && hdr[i+2] == 110 && hdr[i+3] == 116 &&
            hdr[i+4] == 101 && hdr[i+5] == 110 && hdr[i+6] == 116 && hdr[i+7] == 45 &&
            hdr[i+8] == 76 && hdr[i+9] == 101 && hdr[i+10] == 110 && hdr[i+11] == 103 &&
            hdr[i+12] == 116 && hdr[i+13] == 104 && hdr[i+14] == 58) {
            u64 hp = i + 15;
            while (hp < hdr_end && (hdr[hp] == 32 || hdr[hp] == 9)) { hp = hp + 1; }
            while (hp < hdr_end && hdr[hp] >= 48 && hdr[hp] <= 57) {
                clen = clen * 10 + (u64)(hdr[hp] - 48);
                hp = hp + 1;
            }
            have_len = 1;
            break;
        }
        i = i + 1;
    }

    i64 ofd = sys_open(out_path, 577, 420);
    if (syscall_error((u64)ofd) == 1) {
        sys_close(fd); mfree(hdr); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1);
    }

    u64 written = 0;
    u64 left = hdr_len - hdr_end;
    u64 off = 0;
    while (off < left) {
        u64 w = sys_write((u64)ofd, hdr + hdr_end + off, left - off);
        if (syscall_error(w) == 1) { sys_close((u64)ofd); sys_close(fd); mfree(hdr); mfree(host); mfree(path); mfree(req); mfree(body); return(0 - 1); }
        off = off + w;
        written = written + w;
    }

    while (1) {
        if (have_len == 1 && written >= clen) { break; }
        if (written >= 67108864) { break; } // 64 MiB safety bound
        u64 want = 262144;
        if (have_len == 1) {
            u64 rem = clen - written;
            if (rem < want) { want = rem; }
        }
        u8 dummy_addr[16];
        u64 alen = 16;
        i64 n = sys_recvfrom(fd, body, want, 0, dummy_addr*adr, alen*adr);
        if (n <= 0) { break; }
        u64 wo = 0;
        while (wo < (u64)n) {
            u64 w = sys_write((u64)ofd, body + wo, (u64)n - wo);
            if (syscall_error(w) == 1) { break; }
            wo = wo + w;
        }
        if (wo != (u64)n) { break; }
        written = written + (u64)n;
    }
    sys_close((u64)ofd);
    sys_close(fd);
    mfree(hdr); mfree(host); mfree(path); mfree(req);
    if (written == 0 || (have_len == 1 && written != clen)) {
        sys_unlink(out_path);
        mfree(body);
        return(0 - 1);
    }
    mfree(body);
    return(0);
}
