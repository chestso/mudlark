#!/bin/bash
# make-dist-app.sh — assemble a portable macOS .app bundle of mudlark.
#
# Produces a ZIP containing a .app bundle that runs without Homebrew installed.
# Layout inside the ZIP:
#
#   mudlark-<version>-macos-<arch>/
#     Mudlark.app/
#       Contents/
#         Info.plist
#         PkgInfo
#         MacOS/
#           mudlark          — wrapper script (sets MUDLARK_HOME, then runs real)
#           mudlark.real     — the client executable
#         Frameworks/
#           *.dylib          — all runtime dylib dependencies
#         Resources/
#           share/mudlark/lisp/init.lisp
#           share/mudlark/lisp/contrib/*.lisp
#           share/emacs/site-lisp/tintin-mode.el
#           share/icons/hicolor/scalable/apps/mudlark.svg
#           mudlark.icns
#     README-PORTABLE.txt
#
# Usage (invoked from the top-level Makefile):
#   make dist-app
#
# Or directly:
#   scripts/make-dist-app.sh [BUILD_DIR] [SRC_DIR]
#
# BUILD_DIR defaults to "build", SRC_DIR defaults to the repo root.
# The resulting file is mudlark-<version>-macos-<arch>.zip.

set -eu

# Resolve paths
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="${2:-$(cd "$SCRIPT_DIR/.." && pwd)}"
BUILD_DIR="${1:-$SRC_DIR/build}"

# Get version from the same script configure uses
VERSION="$("$SRC_DIR/build-aux/git-version.sh" "$SRC_DIR" 2>/dev/null || echo "0.0.0-unknown")"

# --- Binary -----------------------------------------------------------------
# libtool wraps the real binary in .libs/ — use that if it exists.
REAL_EXE="$BUILD_DIR/src/mudlark"
if [ -f "$BUILD_DIR/src/.libs/mudlark" ]; then
	REAL_EXE="$BUILD_DIR/src/.libs/mudlark"
fi

# Detect target architecture from the built binary
ARCH=$(file "$REAL_EXE" 2>/dev/null | grep -oq 'arm64\|aarch64' && echo "arm64" || echo "x86_64")
PKG_NAME="mudlark-${VERSION}-macos-${ARCH}"
STAGE_DIR="$SRC_DIR/$PKG_NAME"
APP_DIR="$STAGE_DIR/Mudlark.app"
ZIP_FILE="$SRC_DIR/${PKG_NAME}.zip"

echo "==> Packaging mudlark $VERSION (macOS $ARCH)"

# Fresh staging directory
rm -rf "$STAGE_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" \
	"$APP_DIR/Contents/Frameworks" \
	"$APP_DIR/Contents/Resources/share/mudlark/lisp/contrib" \
	"$APP_DIR/Contents/Resources/share/emacs/site-lisp" \
	"$APP_DIR/Contents/Resources/share/icons/hicolor/scalable/apps"

# --- Binary -----------------------------------------------------------------
echo "==> Copying mudlark (from $REAL_EXE)"
cp "$REAL_EXE" "$APP_DIR/Contents/MacOS/mudlark.real"

# --- Bundle dylibs ----------------------------------------------------------
echo "==> Bundling dylibs"
DYLIB_DIR="$APP_DIR/Contents/Frameworks"

# Read load commands rather than splitting otool -L output on spaces.
# LC_ID_DYLIB is the library's own name, not a dependency to bundle.
macho_dependencies() {
	local commands
	commands=$(otool -l "$1") || return 1
	printf '%s\n' "$commands" | awk '
		$1 == "cmd" {
			dependency = ($2 ~ /^LC_(LOAD|LOAD_WEAK|REEXPORT|LOAD_UPWARD|LAZY_LOAD)_DYLIB$/)
		}
		dependency && $1 == "name" {
			sub(/^[[:space:]]*name /, "")
			sub(/ \(offset [0-9]+\)$/, "")
			print
			dependency = 0
		}'
}

# Resolve a relative install name the way dyld would: next to the
# referrer (a shared formula installs its libraries side by side), then
# through the referrer's LC_RPATHs, then the usual Homebrew prefixes.
# Prints the resolved path, or nothing when it stays unresolved.
resolve_dependency() {
	local dep="$1" referrer="$2" name dir candidate
	name="${dep##*/}"

	{
		if [ -n "$referrer" ]; then
			dirname "$referrer"
		fi
		if [ -n "$referrer" ] && [ -f "$referrer" ]; then
			otool -l "$referrer" | awk '
				$1 == "cmd" { rpath = ($2 == "LC_RPATH") }
				rpath && $1 == "path" {
					sub(/^[[:space:]]*path /, "")
					sub(/ \(offset [0-9]+\)$/, "")
					print
					rpath = 0
				}'
		fi
		printf '%s\n' "${HOMEBREW_PREFIX:-}/lib" /opt/homebrew/lib /usr/local/lib
	} | while IFS= read -r dir; do
		[ -n "$dir" ] || continue
		case "$dir" in
		"@loader_path"*) dir="$(dirname "$referrer")/${dir#@loader_path}" ;;
		esac
		candidate="$dir/$name"
		if [ -f "$candidate" ]; then
			printf '%s\n' "$candidate"
			break
		fi
	done
}

bundle_dylib() {
	local lib_path="$1" referrer="${2:-}"
	local base deps dep resolved
	case "$lib_path" in
	/usr/lib/* | /System/Library/*) return ;;
	/*) ;;
	*)
		resolved="$(resolve_dependency "$lib_path" "$referrer")"
		if [ -z "$resolved" ]; then
			echo "ERROR: Cannot bundle unresolved dependency: $lib_path" >&2
			exit 1
		fi
		echo "  resolving: $lib_path -> $resolved"
		lib_path="$resolved"
		;;
	esac
	if [ ! -f "$lib_path" ]; then
		echo "ERROR: Dependency not found: $lib_path" >&2
		exit 1
	fi
	base="$(basename "$lib_path")"

	# Copies remain unmodified until the full dependency graph is collected.
	if [ -f "$DYLIB_DIR/$base" ]; then
		if ! cmp -s "$lib_path" "$DYLIB_DIR/$base"; then
			echo "ERROR: Different dependencies share the name $base: $lib_path" >&2
			exit 1
		fi
		return
	fi

	echo "  bundling: $base"
	cp "$lib_path" "$DYLIB_DIR/$base"
	chmod 755 "$DYLIB_DIR/$base"

	# Recurse into the dylib's own dependencies
	deps=$(macho_dependencies "$lib_path")
	while IFS= read -r dep; do
		[ -n "$dep" ] || continue
		bundle_dylib "$dep" "$lib_path"
	done <<EOF
$deps
EOF
}

# Process the main binary's dependencies
MAIN_DEPS=$(macho_dependencies "$REAL_EXE")
while IFS= read -r dep; do
	[ -n "$dep" ] || continue
	bundle_dylib "$dep" "$REAL_EXE"
done <<EOF
$MAIN_DEPS
EOF

# install_name_tool warns whenever it edits a signed Mach-O. Homebrew ships
# signed dylibs, and the bundle is ad-hoc signed again after relocation, so
# drop the build-host signature before editing to keep CI output clean.
drop_signature() {
	local binary="$1"
	codesign --remove-signature "$binary" 2>/dev/null || true
}

# Bind every non-system edge to this bundle, including transitive edges.
# Explicit loader paths cannot accidentally prefer an installed Homebrew lib.
relocate_macho() {
	local binary="$1" relative_dir="$2"
	local deps dep commands rpaths rpath
	drop_signature "$binary"
	deps=$(macho_dependencies "$binary")
	while IFS= read -r dep; do
		case "$dep" in
		"" | /usr/lib/* | /System/Library/*) continue ;;
		esac
		install_name_tool -change "$dep" "$relative_dir/$(basename "$dep")" "$binary"
	done <<EOF
$deps
EOF
	commands=$(otool -l "$binary")
	rpaths=$(printf '%s\n' "$commands" | awk '
		$1 == "cmd" { rpath = ($2 == "LC_RPATH") }
		rpath && $1 == "path" {
			sub(/^[[:space:]]*path /, "")
			sub(/ \(offset [0-9]+\)$/, "")
			print
			rpath = 0
		}')
	while IFS= read -r rpath; do
		[ -n "$rpath" ] || continue
		install_name_tool -delete_rpath "$rpath" "$binary"
	done <<EOF
$rpaths
EOF
}

for dylib in "$DYLIB_DIR"/*; do
	[ -f "$dylib" ] || continue
	relocate_macho "$dylib" '@loader_path'
	install_name_tool -id "@rpath/$(basename "$dylib")" "$dylib"
done
relocate_macho "$APP_DIR/Contents/MacOS/mudlark.real" '@loader_path/../Frameworks'

# --- Data files -------------------------------------------------------------
echo "==> Copying data files (lisp scripts, emacs, icons)"
cp "$SRC_DIR/lisp/init.lisp" \
	"$APP_DIR/Contents/Resources/share/mudlark/lisp/init.lisp"
for f in "$SRC_DIR"/lisp/contrib/*.lisp; do
	cp "$f" "$APP_DIR/Contents/Resources/share/mudlark/lisp/contrib/"
done
if [ -f "$SRC_DIR/emacs/tintin-mode.el" ]; then
	cp "$SRC_DIR/emacs/tintin-mode.el" \
		"$APP_DIR/Contents/Resources/share/emacs/site-lisp/tintin-mode.el"
fi
if [ -f "$SRC_DIR/icons/hicolor/scalable/apps/mudlark.svg" ]; then
	cp "$SRC_DIR/icons/hicolor/scalable/apps/mudlark.svg" \
		"$APP_DIR/Contents/Resources/share/icons/hicolor/scalable/apps/mudlark.svg"
fi

# --- Info.plist -------------------------------------------------------------
echo "==> Writing Info.plist"
cat >"$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Mudlark</string>
    <key>CFBundleDisplayName</key>
    <string>Mudlark</string>
    <key>CFBundleIdentifier</key>
    <string>so.chestso.mudlark</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleExecutable</key>
    <string>mudlark</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>mudlark.icns</string>
    <key>LSMinimumSystemVersion</key>
    <string>11.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
PLIST

# Generate .icns from SVG if tools are available, else skip
if command -v rsvg-convert >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
	echo "==> Generating app icon"
	ICONSET="$APP_DIR/Contents/Resources/icon.iconset"
	mkdir -p "$ICONSET"
	for size in 16 32 64 128 256 512; do
		rsvg-convert -w "$size" -h "$size" \
			"$SRC_DIR/icons/hicolor/scalable/apps/mudlark.svg" \
			-o "$ICONSET/icon_${size}x${size}.png"
	done
	iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/mudlark.icns"
	rm -rf "$ICONSET"
else
	echo "  WARNING: rsvg-convert or iconutil not found — skipping icon"
fi

# --- Docs -------------------------------------------------------------------
echo "==> Copying documentation"
for doc in README.md COPYING; do
	if [ -f "$SRC_DIR/$doc" ]; then
		cp "$SRC_DIR/$doc" "$STAGE_DIR/$doc"
	fi
done

# --- PkgInfo ----------------------------------------------------------------
echo "APPL????" >"$APP_DIR/Contents/PkgInfo"

# --- Launcher wrapper -------------------------------------------------------
# The executable in Contents/MacOS/mudlark is a wrapper script that sets
# MUDLARK_HOME so the Lisp loader finds the bundled share/mudlark, then
# launches the real binary from whatever directory the user is in.
cat >"$APP_DIR/Contents/MacOS/mudlark" <<WRAPPER
#!/bin/bash
RES_DIR="\$(dirname "\$0")/../Resources"
export MUDLARK_HOME="\$RES_DIR/share/mudlark"
exec "\$(dirname "\$0")/mudlark.real" "\$@"
WRAPPER
chmod 755 "$APP_DIR/Contents/MacOS/mudlark"

# Mach-O edits invalidate existing signatures. Sign only after all relocation
# is complete, then verify the bytes that will enter the ZIP.
echo "==> Signing and verifying bundled Mach-O files"
for dylib in "$DYLIB_DIR"/*; do
	[ -f "$dylib" ] || continue
	codesign --force --sign - "$dylib"
	codesign --verify --strict "$dylib"
done
codesign --force --sign - "$APP_DIR/Contents/MacOS/mudlark.real"
codesign --verify --strict "$APP_DIR/Contents/MacOS/mudlark.real"

# --- README -----------------------------------------------------------------
echo "==> Writing README-PORTABLE.txt"
cat >"$STAGE_DIR/README-PORTABLE.txt" <<'README'
Mudlark (macOS Portable)
========================

This is a self-contained .app bundle of mudlark.

Quick start:
  1. Extract the ZIP.
  2. Drag Mudlark.app to /Applications (or anywhere).
  3. Run it from a terminal (mudlark is a terminal program):
       /path/to/Mudlark.app/Contents/MacOS/mudlark
       /path/to/Mudlark.app/Contents/MacOS/mudlark mud.example.org 4000

The bundle includes all required dylibs and Lisp scripts. No Homebrew
or external dependencies needed. The wrapper sets MUDLARK_HOME to the
bundled share/mudlark, so init.lisp and the contrib scripts load from
any working directory.

First launch: the bundle is ad-hoc signed, not notarized, so macOS
quarantines it after a browser download. If Gatekeeper refuses it, open
System Settings > Privacy & Security and click "Open Anyway", or clear
the quarantine flag yourself:
  xattr -dr com.apple.quarantine /path/to/Mudlark.app

Emacs integration:
  Add share/emacs/site-lisp to your load-path, then (require 'tintin-mode).

To uninstall:
  Delete Mudlark.app.
README

# --- Create ZIP -------------------------------------------------------------
echo "==> Creating ZIP: $(basename "$ZIP_FILE")"
rm -f "$ZIP_FILE"
(cd "$SRC_DIR" && zip -r -9 "$(basename "$ZIP_FILE")" "$PKG_NAME" >/dev/null)

# Clean up staging dir
rm -rf "$STAGE_DIR"

echo "==> Done: $ZIP_FILE"
echo "    Size: $(du -h "$ZIP_FILE" | cut -f1)"
