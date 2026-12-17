# upac

`upac` is a package manager for Linux-like environments. It installs
software from `.build` recipes: the source is downloaded, built, and
staged into a temporary directory, and only then are the files copied
into the system and recorded in the package database. Packages are
normally built from source, but long-to-compile ones can also be
installed from prebuilt binary packages (`-b`/`--binary`).

## Quick start

```sh
upac -u                              # sync the package repository
upac ogr:app-misc/tree               # build and install a package
upac -b ogr:dev-libs/expat           # install the prebuilt binary, if any
upac -l                              # list installed packages
upac -r tree                         # remove a package and its files
```

Most operations need root. Exit status is 0 on success, non-zero on
failure.

## Features

- Dependency resolution as an ordered transaction, with cycle detection.
- Prebuilt binary packages: with `-b`, exactly one tarball per package
  is fetched from the binary repository and installed without
  compiling; anything unavailable falls back to a source build.
- `--no-dependencies` (`-ndp`) to install one package without its
  dependencies.
- Local recipes from `/etc/upac/local`.
- File-ownership tracking with conflict warnings, and removal by
  recorded file list.
- Fuzzy repository search.
- Native HTTP downloads and tar extraction; `curl`, `wget`, `tar` and
  `git` are used only where needed (HTTPS, compressed archives,
  repository sync).

## Commands

```text
upac ogr:<category>/<package>   Install from official repo
upac -b ogr:<...>               Prefer prebuilt binary package (--binary)
upac -ndp ogr:<...>             Install without dependencies (--no-dependencies)
upac local:<package>            Install from local build file
upac -r <package>               Remove package
upac -U [package]               Update all or specific package
upac -s ogr:<query>             Search official repo (fuzzy)
upac -s local:<query>           Search local packages
upac -l                         List installed packages
upac -u                         Update package database
upac help                       Show this help
```

## Repositories

- Source recipes: [UTMSit/gitupacrep](https://github.com/UTMSit/gitupacrep),
  synced to `/var/cache/upac/repo` by `upac -u`.
- Binary packages: [UTMSit/gitupacrep-bin](https://github.com/UTMSit/gitupacrep-bin).
  The repository is not cloned; `-b` fetches only the needed tarball
  (`<category>/<name>-<version>-r<revision>.tar.xz`, cached in
  `/var/cache/upac/binpkgs`). The base URL can be overridden with the
  `UPAC_BIN_URL` environment variable.

`tools/mkbinpkg.sh` creates binary packages from installed packages
or staging trees. See `HANDBOOK.txt` for the full manual, including
how to write recipes and create binary packages.

## Building from source

Requires `wand2c` and the installed `libw` standard library.

```sh
wand2c main.w -o upac -fp
# or
umk build
```

Install:

```sh
sudo umk install
```

## Layout

- `main.w` - CLI entry point
- `upac.wh` - shared types/constants
- `util.w` - common helpers, path/fs/string utilities
- `sysx.w` - extra syscall wrappers not covered by current libw
- `db.w` - installed package database
- `build.w` - .build parsing, version/dependency helpers
- `repo.w` - repository sync/search/load, binary package lookup
- `install.w` - fetch/build/stage/install, transaction graph
- `remove.w` - package removal
- `search.w` - local package search
- `update.w` - package updates
- `archive.w` - native tar/stored-zip extraction, bounded fallback for compressed formats
- `net.w` - native DNS + HTTP downloader (no curl for plain HTTP URLs)
- `tools/mkbinpkg.sh` - create binary packages for gitupacrep-bin

## Tests

```sh
umk test
# or, after building:
./tests/run.sh
```

The test suite uses user namespaces and bind mounts, so it does not modify host
system directories. It covers CLI basics, repository install/search, file
ownership tracking, conflict detection, removal, local installs, native HTTP
download, native tar extraction, binary package installs with source
fallback, and `--no-dependencies` installs.
