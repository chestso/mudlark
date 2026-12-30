dnl configure.ac - Autoconf configuration for mudlark
dnl Process this file with autoconf to produce a configure script.

AC_PREREQ([2.69])
AC_INIT([mudlark],
        m4_esyscmd_s([cat version 2>/dev/null || echo "0.0.0-unknown"]),
        [thomasc1971@hotmail.com])
AC_CONFIG_SRCDIR([src/telnet.c])
AC_CONFIG_HEADERS([config.h])
AC_CONFIG_AUX_DIR([build-aux])
AC_CONFIG_MACRO_DIR([m4])
AC_CANONICAL_HOST

dnl Detect target platform
case "$host_os" in
  mingw*|msys*) host_windows=yes ;;
  *)            host_windows=no ;;
esac
AM_CONDITIONAL([HOST_WINDOWS], [test "x$host_windows" = "xyes"])

AM_INIT_AUTOMAKE([1.14 foreign subdir-objects -Wall -Werror])
AM_SILENT_RULES([yes])

dnl Recompute the version at configure time so a rebuild after new commits
dnl picks up the current version without needing to re-run autoreconf. Falls
dnl back to PACKAGE_VERSION (set at autoreconf time via m4_esyscmd_s above)
dnl for tarball builds where build-aux/git-version.sh has nothing to read.
MUDLARK_VERSION=`"$srcdir/build-aux/git-version.sh" "$srcdir" 2>/dev/null`
AS_IF([test -z "$MUDLARK_VERSION"],
      [MUDLARK_VERSION="$PACKAGE_VERSION"])
AC_SUBST([MUDLARK_VERSION])
AC_MSG_NOTICE([mudlark version: $MUDLARK_VERSION])
dnl Derive the automake VERSION (and thus the dist tarball name and the
dnl PACKAGE_VERSION/VERSION macros in config.h) from the version recomputed
dnl above, not the one baked into configure by autoreconf.  Without this,
dnl `make dist` after a tag still names the tarball with the autoreconf-time
dnl version, so shipping a new release requires re-running autogen.sh.
PACKAGE_VERSION="$MUDLARK_VERSION"
VERSION="$MUDLARK_VERSION"

dnl MUDLARK_VERSION is exposed to source via the compile-time-generated
dnl mudlark_version.h (see src/Makefile.am), not via config.h.

dnl Check for programs
user_cflags="$CFLAGS"
AC_PROG_CC
AC_PROG_RANLIB
AM_PROG_AR

dnl Build mode selection (--enable-release > --enable-debug > default ASan)
AC_ARG_ENABLE([debug],
  [AS_HELP_STRING([--enable-debug],
    [unsanitized debug build (-O0 -g3, no ASan)])],
  [enable_debug=$enableval],
  [enable_debug=no])

AC_ARG_ENABLE([release],
  [AS_HELP_STRING([--enable-release],
    [optimized release build (-O3 -DNDEBUG)])],
  [enable_release=$enableval],
  [enable_release=no])

if test "x$enable_release" = "xyes"; then
  CFLAGS="-O3 -DNDEBUG"
  AC_MSG_NOTICE([Release mode: CFLAGS set to -O3 -DNDEBUG])
elif test "x$enable_debug" = "xyes"; then
  CFLAGS="-O0 -g3"
  AC_MSG_NOTICE([Debug mode: CFLAGS set to -O0 -g3])
elif test "x$user_cflags" = "x"; then
  dnl ASan/UBSan is not available on Windows/MinGW. Fall back to
  dnl unsanitized debug when building natively on Windows (MinGW
  dnl does not ship libasan/libubsan).
  if test "x$host_windows" = "xyes"; then
    CFLAGS="-O1 -g3 -fno-omit-frame-pointer -fno-common"
    AC_MSG_NOTICE([Debug mode (no ASan on Windows): CFLAGS=$CFLAGS])
  else
    CFLAGS="-O1 -g3 -fno-omit-frame-pointer -fno-common -fsanitize=address,undefined -fno-sanitize-recover=undefined"
    LDFLAGS="-fsanitize=address,undefined $LDFLAGS"
    AC_MSG_NOTICE([ASan+UBSan mode (default): CFLAGS=$CFLAGS])
  fi
fi

dnl Check for pkg-config
PKG_PROG_PKG_CONFIG

dnl Check for ditty
dnl The minimum is the release mudlark is built and tested against; the CI
dnl dependency pins in .github/workflows/windows.yml and macos.yml track the
dnl same version (bump them together). ditty signals by non-local exit since
dnl 0.9.0 (lisp_raise* / lisp_try*, with lisp_eval_string replaced by
dnl lisp_try_eval_string), so the C↔Lisp seam here is written against the
dnl protected API; the older error-as-value API no longer exists.
dnl
dnl 0.17.0 is the floor: every interpreter is a Lisp * (lisp_new / lisp_env /
dnl lisp_free), builtins take it as their first parameter, and the interpreter
dnl no longer reaches the filesystem, environment or terminal by default —
dnl fs/os/tty are host-granted modules (lisp_register_*), and the file and
dnl tty builtins live under those prefixes (fs:open, fs:expand, os:getenv,
dnl tty:write, ...). 0.17.0 also introduces package namespaces and macro
dnl hygiene. The floor is 0.17.0, the release this tree ships against.
PKG_CHECK_MODULES([DITTY], [ditty >= 0.17.0])

dnl Check for nacre
dnl nacre's runtime API is not stable across releases (the I/O-source seam,
dnl TuiColor carriers, the textinput geometry reset), so the floor is the
dnl release this tree compiles against — again matched by the CI pin.
dnl 0.18.0 is the floor: inline components stay inside the terminal width
dnl (TuiListPopup clips its title and note rows, TuiStatusLine hard-trims on a
dnl grapheme boundary) and tui_transcript_view() returns the number of rows it
dnl emitted.
dnl 0.17.0 is the floor: 0.16.0 deleted tui_runtime_wakeup (a loop callback's
dnl post or model change is drained and painted in its own iteration) and
dnl 0.14.0 deleted TuiView.alt_screen (render_mode owns the screen buffer).
dnl 0.17.0 is the release that carries both, and its OSC 5522 clipboard API is
dnl the current probe/parser shape.
dnl For the record, 0.12.0 carries the rename from boba
dnl to nacre (pkg-config module `nacre`, headers under include/nacre/); the
dnl tui_* C API is unchanged by it. Below that the module is named `boba` and
dnl pkg-config cannot find what this tree asks for. For the record, 0.11.0 is
dnl where tui_msg_stream_text() took a
dnl TuiStreamReading (TUI_STREAM_LINES / TUI_STREAM_TERMINAL), the 0.10.0
dnl `_ex` twin having been folded away, and the older three-argument call no
dnl longer exists. The transcript's commit pass (0.10.1) also owns the UTF-8
dnl tail and the SGR state, which is what lets echo() hand over a chunk cut
dnl anywhere. 0.11.1–0.11.4 fix behaviour this tree relies on: Escape on a
dnl terminal without the kitty protocol, the tick deadline and the Windows
dnl stdin-reader teardown, a quadratic paste in the textinput, and raw mode
dnl entered before the first paint. 0.11.5 adds the kitty width rule, which
dnl TERM=xterm-kitty now installs by itself, so a variation selector measures
dnl against the codepoint it follows and server text paints the width kitty
dnl draws.
PKG_CHECK_MODULES([NACRE], [nacre >= 0.18.0])

dnl Platform-specific socket libraries
case "$host_os" in
    mingw*|msys*)
        SOCKET_LIBS="-lws2_32"
        ;;
    *)
        SOCKET_LIBS=""
        ;;
esac
AC_SUBST([SOCKET_LIBS])

dnl Check for header files
AC_CHECK_HEADERS([stdlib.h string.h unistd.h termios.h sys/ioctl.h sys/select.h arpa/inet.h netdb.h])

dnl Check for typedefs and structures
AC_TYPE_SIZE_T
AC_TYPE_SSIZE_T

dnl Check for library functions
AC_CHECK_FUNCS([memset socket select getaddrinfo])

dnl Output files
AC_CONFIG_FILES([
    Makefile
    include/Makefile
    src/Makefile
    lisp/Makefile
    emacs/Makefile
    tests/Makefile
])

AC_OUTPUT
