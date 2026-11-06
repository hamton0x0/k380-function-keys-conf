#!/bin/sh
# Kept for compatibility. hidapi's prefix is resolved with `brew --prefix`, which
# points at /usr/local on Intel Homebrew and /opt/homebrew on Apple Silicon, so
# the build script is the same on both platforms.
exec "$(dirname "$0")/build_Apple_Silicon.sh" "$@"
