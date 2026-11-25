sc.true

#import <syscall>
#import <string>
#import <io>
#import <unistd>
#import "util"
#import "upac"
#import "repo"

export fn upac_search_local(u8* query) -> i64 {
    print_string("[upac] Searching local packages for '");
    print_string(query);
    print_string("':\n");

    DIR* dir = opendir("/etc/upac/local");
    if (dir == null) {
        print_string("  (no local packages directory)\n");
        return(0);
    }

    u64 found = 0;
    u8* entry = readdir(dir);
    while (entry != null) {
        if (upac_ends_with(entry, ".build") == 1) {
            if (upac_contains(entry, query) == 1) {
                print_string("  ");
                print_string(entry);
                print_char(10);
                found = 1;
            }
        }
        entry = readdir(dir);
    }
    closedir(dir);

    if (found == 0) {
        print_string("  (no matches)\n");
    }
    return(0);
}
