#!/bin/bash
# Refresh the CRMLines SwiftPM target from an immutable rmlines-lib revision.
#
#   Scripts/update-clib.sh <rmlines-lib checkout> [ref]
#
# ref defaults to HEAD; a release vendors its tag (e.g. v1.1.4). Only
# committed content is copied, so the checkout's working tree may be dirty.
# macOS only: replacing an existing target swaps directories with renamex_np.
set -euo pipefail
[[ $# == 1 || $# == 2 ]] || { echo "usage: $0 <rmlines-lib checkout> [ref]" >&2; exit 2; }
src=$(cd "$1" && pwd -P)
ref=${2:-HEAD}
root=$(cd "$(dirname "$0")/.." && pwd -P)
commit=$(git -C "$src" rev-parse --verify "$ref^{commit}")
version=$(git -C "$src" describe --tags --always "$commit")
tree=$(mktemp -d "$root/Sources/.CRMLines.XXXXXX")
trap 'rm -rf "$tree"' EXIT
git -C "$src" archive "$commit" src include LICENSE COPYRIGHT | tar -x -C "$tree"
test -s "$tree/include/rmlines/rmlines.h"
test -s "$tree/src/rm_parser.c"
echo "$version" > "$tree/VERSION"
echo "$commit" > "$tree/COMMIT"
# Swift's Clang importer reads modules in C17 mode, where constexpr and bare
# bool do not exist. The C objects themselves compile with C23 semantics.
cat > "$tree/include/CRMLines.h" <<'HEADER'
#if !defined(__cplusplus) && __STDC_VERSION__ < 202311L
#include <stdbool.h>
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wc23-extensions"
#include <assert.h>
#define constexpr static const
#include "rmlines/rmlines.h"
#undef constexpr
#pragma clang diagnostic pop
#else
#include "rmlines/rmlines.h"
#endif
HEADER
cat > "$tree/include/module.modulemap" <<'MAP'
module CRMLines {
    header "CRMLines.h"
    export *
}
MAP
# macOS renamex_np exchanges two directory names in one filesystem operation.
python3 - "$tree" "$root/Sources/CRMLines" <<'PY'
import ctypes
import os
import sys

source, dest = map(os.fsencode, sys.argv[1:])
if os.path.exists(dest):
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.renamex_np(source, dest, 2):
        raise OSError(ctypes.get_errno(), "cannot exchange vendored directories")
else:
    os.rename(source, dest)
PY
echo "vendored rmlines-lib $version at $commit"
