#ifndef UPAC_CONFIG_H
#define UPAC_CONFIG_H

#define UPAC_VERSION "1.0"
#define UPAC_DB_PATH "/var/lib/upac/installed.db"
#define UPAC_FILES_DIR "/var/lib/upac/files"
#define UPAC_CACHE_DIR "/var/cache/upac"
#define UPAC_REPO_CACHE_DIR UPAC_CACHE_DIR "/repo"
#define UPAC_BUILD_DIR "/tmp/upac-build"
#define UPAC_STAGING_DIR "/tmp/upac-staging"
#define UPAC_REPO_URL "https://github.com/UTMSit/gitupacrep"
#define UPAC_LOCAL_DIR "/etc/upac/local"

typedef struct {
    const char *name;
    const char *version;
    int revision;
    const char *depends[16];
    const char *url;
} PackageInfo;

#endif
