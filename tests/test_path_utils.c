/* test_path_utils.c - executable-relative path resolution.
 *
 * path_get_exe_directory() must name the directory of the RUNNING
 * executable, not the working directory: the Lisp loader's installed and
 * exe-relative search paths walk from it. Linux answers through
 * /proc/self/exe, macOS through _NSGetExecutablePath, Windows through
 * GetModuleFileName; a getcwd() fallback answers the wrong question
 * wherever /proc is absent, so the test changes directory first.
 */

#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef _WIN32
#include <direct.h>
#define mkdir_one(path) _mkdir(path)
#else
#include <sys/stat.h>
#define mkdir_one(path) mkdir((path), 0700)
#endif

#include "path_utils.h"

int main(int argc, char **argv)
{
    (void)argc;

    /* Stand in the directory the harness launched this binary from, so
     * the cwd below names the executable's own directory. */
    char arg0[TELNET_MAX_PATH];
    snprintf(arg0, sizeof(arg0), "%s", argv[0]);
    char *slash = strrchr(arg0, '/');
#ifdef _WIN32
    char *backslash = strrchr(arg0, '\\');
    if (backslash && (!slash || backslash > slash)) {
        slash = backslash;
    }
#endif
    if (slash) {
        *slash = '\0';
        assert(chdir(arg0) == 0);
    }
    char expected_dir[TELNET_MAX_PATH];
    assert(getcwd(expected_dir, sizeof(expected_dir)) != NULL);

    /* A working directory that certainly does not contain the binary. */
    char workdir[TELNET_MAX_PATH];
    snprintf(workdir, sizeof(workdir), "%s/mudlark-path-test-%ld", expected_dir,
             (long)getpid());
    assert(mkdir_one(workdir) == 0);
    assert(chdir(workdir) == 0);

    char *got = path_get_exe_directory();
    assert(got != NULL);
    size_t len = strlen(got);
    while (len > 0 && (got[len - 1] == '/' || got[len - 1] == '\\')) {
        got[--len] = '\0';
    }
    if (strcmp(got, expected_dir) != 0) {
        fprintf(stderr,
                "FAIL: exe directory is '%s', expected '%s' (cwd is '%s')\n",
                got, expected_dir, workdir);
        free(got);
        return 1;
    }
    free(got);

    assert(chdir(expected_dir) == 0);
    assert(rmdir(workdir) == 0);
    printf("test_path_utils: all tests passed\n");
    return 0;
}
