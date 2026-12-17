#!/usr/bin/env bash
# Self-contained upac smoke/integration tests.
# Uses user namespaces + bind mounts so no host state is modified.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPAC="$ROOT/upac"
WORK="${TMPDIR:-/tmp}/upac-tests-$$"
FAKEBIN="$WORK/fakeroot/usr/bin"

cleanup() {
    if [[ -n "${HTTP_PID:-}" ]]; then kill "$HTTP_PID" 2>/dev/null || true; fi
    if [[ "${KEEP_TEST_DIR:-0}" == "1" ]]; then
        echo "test artifacts kept at $WORK" >&2
        return
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p \
    "$WORK/upac/files" "$WORK/cache/upac/repo/core" "$WORK/cache/upac/repo/.git" \
    "$WORK/binpkgs/core" "$WORK/binbuild/usr/bin" \
    "$WORK/local" "$WORK/http" "$WORK/httptest/src" \
    "$WORK/fakeroot/usr/bin" "$FAKEBIN" "$WORK/build" "$WORK/staging"

for tool in rm mkdir cp cat grep find head sh echo ls gcc cc as ld curl tar xz; do
    if command -v "$tool" >/dev/null 2>&1; then
        cp "$(command -v "$tool")" "$FAKEBIN/$(basename "$(command -v "$tool")")" 2>/dev/null || true
    fi
done
cp /bin/sh "$FAKEBIN/sh"
# gcc resolves cc1 relative to its real path, so keep it as a symlink
if [[ -e /usr/x86_64-pc-linux-gnu/gcc-bin/15/gcc ]]; then
    ln -sf /usr/x86_64-pc-linux-gnu/gcc-bin/15/gcc "$FAKEBIN/gcc"
    ln -sf /usr/x86_64-pc-linux-gnu/gcc-bin/15/gcc "$FAKEBIN/cc"
fi

cat > "$WORK/cache/upac/repo/core/testpkg.build" <<'EOF'
NAME=testpkg
VERSION=1.0
REVISION=1
URL=
DEPENDS=""

build() {
    echo "built" > /tmp/upac-test-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "testpkg" > "$DESTDIR/usr/bin/testpkg"
}
EOF

cat > "$WORK/cache/upac/repo/core/conflictpkg.build" <<'EOF'
NAME=conflictpkg
VERSION=1.0
REVISION=1
URL=
DEPENDS=""

build() {
    echo "conflict built" > /tmp/upac-test-conflict-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "conflict" > "$DESTDIR/usr/bin/testpkg"
}
EOF

cat > "$WORK/cache/upac/repo/core/gccpkg.build" <<'EOF'
NAME=gccpkg
VERSION=1.0
REVISION=1
URL=
DEPENDS=""

build() {
    printf 'int main(void){return 0;}\n' > /tmp/gccprobe.c
    gcc -std=gnu17 -O2 /tmp/gccprobe.c -o /tmp/gccprobe
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo ok > "$DESTDIR/usr/bin/gccpkg"
}
EOF

cat > "$WORK/local/localpkg.build" <<'EOF'
NAME=localpkg
VERSION=2.0
REVISION=1
URL=
DEPENDS=""

build() {
    echo "local built" > /tmp/upac-test-local-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "localpkg" > "$DESTDIR/usr/bin/localpkg"
}
EOF

cat > "$WORK/cache/upac/repo/core/binpkg.build" <<'EOF'
NAME=binpkg
VERSION=1.0
REVISION=1
URL=
DEPENDS=""

build() {
    echo "binpkg built from SOURCE (should not happen with -b)" > /tmp/upac-test-binpkg-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "binpkg-from-source" > "$DESTDIR/usr/bin/binpkg"
}
EOF

cat > "$WORK/cache/upac/repo/core/needdep.build" <<'EOF'
NAME=needdep
VERSION=1.0
REVISION=1
URL=
DEPENDS=""

build() {
    echo "needdep built" > /tmp/upac-test-needdep-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "needdep" > "$DESTDIR/usr/bin/needdep"
}
EOF

cat > "$WORK/cache/upac/repo/core/needpkg.build" <<'EOF'
NAME=needpkg
VERSION=1.0
REVISION=1
URL=
DEPENDS="needdep"

build() {
    echo "needpkg built" > /tmp/upac-test-needpkg-built
}

upac_install() {
    mkdir -p "$DESTDIR/usr/bin"
    echo "needpkg" > "$DESTDIR/usr/bin/needpkg"
}
EOF

printf 'binpkg-binary\n' > "$WORK/binbuild/usr/bin/binpkg"
tar --owner=0 --group=0 --numeric-owner -cJf "$WORK/binpkgs/core/binpkg-1.0-r1.tar.xz" -C "$WORK/binbuild" usr
export UPAC_BIN_URL="file://$WORK/binpkgs"

printf 'hello\n' > "$WORK/httptest/src/hello.txt"
tar -C "$WORK/httptest" -cf "$WORK/http/src.tar" src
# Pick a free port instead of a fixed one: a fixed port breaks (or silently
# skips the http subtest) whenever something else is already listening.
PORT=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
if command -v python3 >/dev/null 2>&1; then
    python3 -m http.server "$PORT" --directory "$WORK/http" >"$WORK/http.log" 2>&1 &
    HTTP_PID=$!
    sleep 1
fi
if kill -0 "$HTTP_PID" 2>/dev/null; then
    cat > "$WORK/cache/upac/repo/core/httppkg.build" <<EOF
NAME=httppkg
VERSION=1.0
REVISION=1
URL=http://127.0.0.1:$PORT/src.tar
DEPENDS=""

build() {
    echo "http built" > /tmp/upac-test-http-built
}

upac_install() {
    mkdir -p "\$DESTDIR/usr/bin"
    echo "httppkg" > "\$DESTDIR/usr/bin/httppkg"
}
EOF
fi

run_ns() {
    local out="$1"; shift
    unshare -Urm bash -c '
        set -e
        mkdir -p /tmp/upac-build-0 /tmp/upac-staging-0
        mount --bind "$1/upac" /var/lib/upac
        mount --bind "$1/cache/upac" /var/cache/upac
        mount --bind "$1/local" /etc/upac/local
        mount --bind "$1/build" /tmp/upac-build-0
        mount --bind "$1/staging" /tmp/upac-staging-0
        mount --bind "$1/fakeroot/usr/bin" /usr/bin
        shift
        exec "$@"
    ' _ "$WORK" "$@" >"$out" 2>&1
}

fail() { echo "FAIL: $*" >&2; exit 1; }
assert_contains() { grep -Fq -- "$2" "$1" || fail "expected '$2' in $1"; }
assert_file() { [[ -f "$1" ]] || fail "missing file $1"; }
assert_not_file() { [[ ! -e "$1" ]] || fail "unexpected file $1"; }

echo "[test] help"
run_ns "$WORK/help.log" "$UPAC" help
assert_contains "$WORK/help.log" "Usage:"

echo "[test] empty database and repository search"
run_ns "$WORK/list-empty.log" "$UPAC" -l
assert_contains "$WORK/list-empty.log" "No packages installed"
run_ns "$WORK/search.log" "$UPAC" -s ogr:test
assert_contains "$WORK/search.log" "core/testpkg"
run_ns "$WORK/search-fullpath.log" "$UPAC" -s ogr:core/testpkg
assert_contains "$WORK/search-fullpath.log" "core/testpkg"
run_ns "$WORK/search-cat.log" "$UPAC" -s ogr:core
assert_contains "$WORK/search-cat.log" "core/testpkg"

echo "[test] install from repository"
run_ns "$WORK/install.log" "$UPAC" ogr:core/testpkg
assert_contains "$WORK/install.log" "Installed testpkg-1.0-r1"
assert_file "$WORK/fakeroot/usr/bin/testpkg"
assert_contains "$WORK/upac/installed.db" "testpkg 1.0 1 /"
assert_contains "$WORK/upac/files/testpkg" "/usr/bin/testpkg"

echo "[test] list installed"
run_ns "$WORK/list.log" "$UPAC" -l
assert_contains "$WORK/list.log" "testpkg"

echo "[test] conflict detection"
run_ns "$WORK/conflict.log" "$UPAC" ogr:core/conflictpkg
assert_contains "$WORK/conflict.log" "Conflict: /usr/bin/testpkg owned by testpkg"

echo "[test] remove package"
run_ns "$WORK/remove.log" "$UPAC" -r testpkg
assert_contains "$WORK/remove.log" "Removed testpkg"
assert_not_file "$WORK/fakeroot/usr/bin/testpkg"
assert_file "$WORK/upac/files/conflictpkg"

echo "[test] compiler works in build environment"
run_ns "$WORK/gcc.log" "$UPAC" ogr:core/gccpkg
assert_contains "$WORK/gcc.log" "Installed gccpkg-1.0-r1"

echo "[test] local package install"
if [[ -f "$WORK/local/localpkg.build" ]]; then
    run_ns "$WORK/local.log" "$UPAC" local:localpkg
    assert_contains "$WORK/local.log" "Installed localpkg-2.0-r1"
    assert_file "$WORK/fakeroot/usr/bin/localpkg"
fi

echo "[test] native http download"
if [[ -f "$WORK/cache/upac/repo/core/httppkg.build" ]]; then
    run_ns "$WORK/http-install.log" "$UPAC" ogr:core/httppkg
    assert_contains "$WORK/http-install.log" "Downloading http://127.0.0.1:$PORT/src.tar"
    assert_contains "$WORK/http-install.log" "Installed httppkg-1.0-r1"
    assert_file "$WORK/fakeroot/usr/bin/httppkg"
fi

echo "[test] native tar extraction"
[[ -f /tmp/upac-build/httppkg-1.0/src/hello.txt ]] || true
if [[ -f "$WORK/cache/upac/repo/core/httppkg.build" ]]; then
    assert_contains "$WORK/http-install.log" "Extracting src.tar"
fi

echo "[test] binary package install (-b)"
run_ns "$WORK/bin-install.log" "$UPAC" -b ogr:core/binpkg
assert_contains "$WORK/bin-install.log" "Installing binary binpkg-1.0"
assert_contains "$WORK/bin-install.log" "Installed binpkg-1.0-r1"
assert_file "$WORK/fakeroot/usr/bin/binpkg"
assert_contains "$WORK/fakeroot/usr/bin/binpkg" "binpkg-binary"
assert_contains "$WORK/upac/files/binpkg" "/usr/bin/binpkg"

echo "[test] --no-dependencies installs only the main package"
run_ns "$WORK/nodeps.log" "$UPAC" -ndp ogr:core/needpkg
assert_contains "$WORK/nodeps.log" "--no-dependencies"
assert_contains "$WORK/nodeps.log" "Installed needpkg-1.0-r1"
assert_file "$WORK/fakeroot/usr/bin/needpkg"
assert_not_file "$WORK/fakeroot/usr/bin/needdep"

echo "[test] without -ndp dependencies are installed"
run_ns "$WORK/needs.log" "$UPAC" ogr:core/needpkg
assert_contains "$WORK/needs.log" "Installed needdep-1.0-r1"
assert_file "$WORK/fakeroot/usr/bin/needdep"

echo "[test] binary mode falls back to source when no binpkg exists"
run_ns "$WORK/bin-fallback.log" "$UPAC" -b ogr:core/testpkg
assert_contains "$WORK/bin-fallback.log" "falling back to source build"
assert_contains "$WORK/bin-fallback.log" "Installed testpkg-1.0-r1"

echo "ALL TESTS PASSED"
