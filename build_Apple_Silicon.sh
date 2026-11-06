#!/bin/sh
# Build k380 and bundle the Homebrew hidapi dylib next to it, so the binary keeps
# working if Homebrew later removes hidapi (brew autoremove treats it as an
# orphan because nothing else depends on it).
set -eu
cd "$(dirname "$0")"

HIDAPI="$(brew --prefix hidapi)"
DYLIB="$HIDAPI/lib/libhidapi.0.dylib"

cc -g k380_conf.c -o k380 "$HIDAPI/lib/libhidapi.dylib"

# Copy the real file (libhidapi.0.dylib is a symlink to the versioned dylib)
# and rewrite the recorded load path to point beside the executable.
cp -Lf "$DYLIB" ./libhidapi.0.dylib
LOAD_PATH="$(otool -D "$DYLIB" | sed -n '2p')"
if [ -z "$LOAD_PATH" ]; then
    echo "build: cannot read the install name of $DYLIB" >&2
    exit 1
fi
install_name_tool -change "$LOAD_PATH" @executable_path/libhidapi.0.dylib k380

# install_name_tool invalidates the code signature; arm64 refuses to run
# unsigned binaries, so re-sign ad-hoc.
codesign --force --sign - k380

otool -L k380
