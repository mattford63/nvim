#!/usr/bin/env bash
# Install kotlin-lsp (the optional second download) into the Mason directory of
# an installed nvim bundle. Run install.sh from the main bundle first.
#
#   tar -xzf kotlin-lsp-linux-x86_64.tar.gz
#   kotlin-lsp/install.sh
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
BUILD_PREFIX=$(cat "$SRC/BUILD_PREFIX")
DATA=${XDG_DATA_HOME:-$HOME/.local/share}/nvim
MASON=$DATA/mason

[ -d "$MASON/packages" ] || { echo "No Mason directory at $MASON: install the main bundle first" >&2; exit 1; }

rm -rf "$MASON/packages/kotlin-lsp"
cp -a "$SRC/packages/kotlin-lsp" "$MASON/packages/"
cp -a "$SRC/bin/." "$MASON/bin/"
grep -rlIF "$BUILD_PREFIX/nvim-bundle/data/nvim" "$MASON/packages/kotlin-lsp" 2>/dev/null |
  while read -r f; do
    sed -i "s#$BUILD_PREFIX/nvim-bundle/data/nvim#$DATA#g" "$f"
  done || true
echo "kotlin-lsp installed in $MASON/packages/kotlin-lsp"
ls "$SRC/bin"
