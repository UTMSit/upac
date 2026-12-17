#!/bin/sh
# mkbinpkg.sh <category>/<name> [staging-dir]
#
# Create a binary package for UTMSit/gitupacrep-bin from either
#   (a) an already-installed package (files list in
#       /var/lib/upac/files/<name>), or
#   (b) a DESTDIR staging tree passed as the second argument.
#
# Writes <BINREPO>/<category>/<name>-<version>-r<revision>.tar.xz
# and copies the source recipe to <BINREPO>/<category>/<name>.build.
# Review with git status/diff in $BINREPO, then commit and push.
#
# Env: BINREPO (default ~/gitupacrep-bin),
#      SRCREPO (default /var/cache/upac/repo)
set -eu

spec=${1:?usage: mkbinpkg.sh <category>/<name> [staging-dir]}
staging=${2:-}

BINREPO=${BINREPO:-$HOME/gitupacrep-bin}
SRCREPO=${SRCREPO:-/var/cache/upac/repo}

case "$spec" in
    */*) cat=${spec%%/*}; name=${spec##*/} ;;
    *) echo "mkbinpkg: expected <category>/<name>, got: $spec" >&2; exit 1 ;;
esac

recipe="$SRCREPO/$cat/$name.build"
[ -f "$recipe" ] || recipe="$SRCREPO/$spec"
[ -f "$recipe" ] || { echo "mkbinpkg: recipe not found: $recipe" >&2; exit 1; }

getvar() {
    # $1 = key; prints value with quotes stripped
    grep "^$1=" "$recipe" | head -1 | cut -d= -f2- | tr -d '"'"'"' \r'
}
ver=$(getvar VERSION)
rev=$(getvar REVISION)
[ -n "$ver" ] || { echo "mkbinpkg: no VERSION in $recipe" >&2; exit 1; }
[ -n "$rev" ] || rev=1
[ -d "$BINREPO/$cat" ] || mkdir -p "$BINREPO/$cat"

tarball="$BINREPO/$cat/$name-$ver-r$rev.tar.xz"

if [ -n "$staging" ]; then
    [ -d "$staging" ] || { echo "mkbinpkg: staging dir missing: $staging" >&2; exit 1; }
    tar --owner=0 --group=0 --numeric-owner -cJf "$tarball" -C "$staging" .
else
    files="/var/lib/upac/files/$name"
    [ -f "$files" ] || { echo "mkbinpkg: not installed (no $files); install it first or pass a staging dir" >&2; exit 1; }
    sed 's|^/||' "$files" > /tmp/mkbinpkg-list.$$
    trap 'rm -f /tmp/mkbinpkg-list.$$' EXIT
    tar --owner=0 --group=0 --numeric-owner -cJf "$tarball" -C / -T /tmp/mkbinpkg-list.$$
fi

cp "$recipe" "$BINREPO/$cat/$name.build"

echo "mkbinpkg: wrote $tarball"
echo "mkbinpkg: copied recipe to $BINREPO/$cat/$name.build"
echo "mkbinpkg: now review (git -C $BINREPO status), commit and push"
