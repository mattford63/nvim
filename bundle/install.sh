#!/usr/bin/env bash
# Install the offline Neovim bundle for the current user (no root needed).
#
#   tar -xzf nvim-bundle-linux-x86_64.tar.gz
#   nvim-bundle/install.sh
#
# Installs Neovim into ~/.local/opt/nvim-<version> (linked as ~/.local/bin/nvim),
# lazygit into ~/.local/bin, the config into ~/.config/nvim and the plugins,
# parsers and Mason tools into ~/.local/share/nvim. Existing ~/.config/nvim and
# ~/.local/share/nvim are moved aside first (*.bak-<timestamp>), never deleted.
# Re-run it with a newer bundle to update.
set -euo pipefail

SRC=$(cd "$(dirname "$0")" && pwd)
BUILD_PREFIX=$(cat "$SRC/BUILD_PREFIX")
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}/nvim
DATA=${XDG_DATA_HOME:-$HOME/.local/share}/nvim
OPT=$HOME/.local/opt
BIN=$HOME/.local/bin
STAMP=$(date +%Y%m%d-%H%M%S)

version=$("$SRC/nvim/bin/nvim" --version | head -1 | awk '{print $2}')
echo "Installing Neovim $version bundle"

# Neovim itself
mkdir -p "$OPT" "$BIN"
rm -rf "$OPT/nvim-$version"
cp -a "$SRC/nvim" "$OPT/nvim-$version"
ln -sfn "$OPT/nvim-$version" "$OPT/nvim"
ln -sfn "$OPT/nvim/bin/nvim" "$BIN/nvim"
cp "$SRC/bin/lazygit" "$BIN/lazygit"

# Config and data: move the old ones aside
for d in "$CONFIG" "$DATA"; do
  if [ -e "$d" ]; then
    mv "$d" "$d.bak-$STAMP"
    echo "Moved old $d to $d.bak-$STAMP"
  fi
done
mkdir -p "$(dirname "$CONFIG")" "$(dirname "$DATA")"
cp -a "$SRC/config/nvim" "$CONFIG"
cp -a "$SRC/data/nvim" "$DATA"
# kotlin-lsp is a separate download: keep it if it was installed before
old=$DATA.bak-$STAMP/mason
if [ -d "$old/packages/kotlin-lsp" ]; then
  mv "$old/packages/kotlin-lsp" "$DATA/mason/packages/"
  for l in "$old"/bin/*; do
    case $(readlink "$l") in ../packages/kotlin-lsp/*) mv "$l" "$DATA/mason/bin/" ;; esac
  done
  echo "Kept the installed kotlin-lsp"
fi

# Paths baked in at build time (Mason wrapper scripts, Python venvs)
grep -rlIF --exclude-dir=.git "$BUILD_PREFIX/nvim-bundle/data/nvim" "$DATA" 2>/dev/null |
  while read -r f; do
    sed -i "s#$BUILD_PREFIX/nvim-bundle/data/nvim#$DATA#g" "$f"
  done || true

# Offline mode: nothing tries to download or update
touch "$DATA/offline"

echo
echo "Done: $(command -v nvim 2>/dev/null || echo "$BIN/nvim (add $BIN to PATH)")"
cat "$SRC/BUILD-INFO.txt" | sed -n '1,4p'

# What the language servers and formatters need on this machine
echo
check() { if eval "$2" >/dev/null 2>&1; then echo "  ok       $1"; else echo "  MISSING  $1 ($3)"; fi; }
echo "Runtime check:"
check "Java 21+" '[ "$(java -version 2>&1 | sed -nE "1s/.*version \"([0-9]+).*/\1/p")" -ge 21 ]' "jdtls won't start"
check "Node 22.22.2+" 'node -e "const [a,b,c]=process.versions.node.split(\".\").map(Number);process.exit(a>22||(a==22&&(b>22||(b==22&&c>=2)))?0:1)"' "pyright, ts_ls, eslint, prettier"
check "python3 at /usr/bin/python3" '[ -x /usr/bin/python3 ]' "black, isort"
check "git" 'command -v git' "lazygit, gitsigns"
