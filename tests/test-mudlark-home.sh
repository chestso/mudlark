#!/usr/bin/env bash
# tmux-driven test for MUDLARK_HOME: the Lisp loader must find init.lisp
# through the environment variable, from any working directory.
#
# The portable launchers (the Windows .cmd, the macOS .app wrapper) point
# MUDLARK_HOME at the bundled share/mudlark and run the binary wherever the
# user happens to be. With the variable in the search path the client comes
# up with the bundled prompt; without it, init.lisp only loads when the cwd
# happens to sit next to lisp/, and the client starts with no prompt, hooks
# or aliases.
#
# Exit code 77 = "skip" per autotools convention.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TOP_SRCDIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
MUDLARK_BIN="${MUDLARK_BIN:-$TOP_SRCDIR/build/src/mudlark}"

if ! command -v tmux >/dev/null 2>&1; then
	echo "tmux not found; skipping" >&2
	exit 77
fi
if [ ! -x "$MUDLARK_BIN" ]; then
	echo "mudlark binary not found at $MUDLARK_BIN; skipping" >&2
	exit 77
fi

SESSION="mudlark-home-$$"
BUNDLE_DIR="$(mktemp -d)"
WORK_DIR="$(mktemp -d)"

cleanup() {
	tmux kill-session -t "$SESSION" 2>/dev/null || true
	rm -rf "$BUNDLE_DIR" "$WORK_DIR"
}
trap cleanup EXIT

# A stand-in bundled data directory: only init.lisp, with a prompt marker
# no other search path could produce.
mkdir -p "$BUNDLE_DIR/lisp"
cat >"$BUNDLE_DIR/lisp/init.lisp" <<'EOF'
(defvar *prompt* "HOMEOK> " "Marker prompt for the MUDLARK_HOME test.")
EOF

# Run from a directory with no lisp/ anywhere near it, so only MUDLARK_HOME
# can answer. The pane stays alive after the client exits (the trailing
# sleep) so a failure can still read what the client left behind.
tmux new-session -d -s "$SESSION" -x 120 -y 40 \
	sh -c "cd '$WORK_DIR' && MUDLARK_HOME='$BUNDLE_DIR' '$MUDLARK_BIN'; sleep 60"

pane() {
	tmux capture-pane -p -t "$SESSION"
}

# Wait for the marker prompt rather than sleeping a fixed amount.
for _ in $(seq 1 50); do
	if pane | grep -qF 'HOMEOK>'; then
		break
	fi
	sleep 0.1
done

if ! pane | grep -qF 'HOMEOK>'; then
	echo "FAIL: the bundled init.lisp did not load through MUDLARK_HOME" >&2
	echo "--- pane ---" >&2
	pane >&2
	echo "------------" >&2
	exit 1
fi
if pane | grep -qF 'Failed to load Lisp file'; then
	echo "FAIL: the loader reported a missing Lisp file" >&2
	pane >&2
	exit 1
fi

tmux send-keys -t "$SESSION" ':quit' Enter
echo "test-mudlark-home: all tests passed"
