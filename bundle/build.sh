#!/usr/bin/env bash
# Build the offline Neovim bundle: Neovim, this config, every plugin at the
# versions in lazy-lock.json, compiled tree-sitter parsers, the Mason tools in
# mason-packages.txt, jdtls and lazygit, in one tarball for a machine that can
# only download GitHub release assets. bundle/install.sh installs it there.
#
# Runs on GitHub Actions (.github/workflows/bundle.yml, ubuntu-24.04) and in a
# local ubuntu:24.04 container. Needs: curl, git, tar, gzip, unzip, a C
# compiler, python3 with venv (the system one: Mason's Python tools are venvs
# tied to it) and node 22 on PATH.
#
# Usage: bundle/build.sh <output dir>
set -euo pipefail

NVIM_VERSION=v0.12.7
TREE_SITTER_VERSION=v0.27.2
LAZYGIT_VERSION=0.67.0
# 1.61.0 is the last jdtls that runs on Java 21; from 1.62 Eclipse's bundles need Java 25
JDTLS_VERSION=1.61.0
KOTLIN_LSP_VERSION=kotlin-lsp/v271.3588.0

# Everything is built under this path; install.sh rewrites it in the files
# that hard-code it (Mason's wrapper scripts, Python venv shebangs).
PREFIX=/tmp/nvim-bundle-build

REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT=$(mkdir -p "$1" && cd "$1" && pwd)
STAGE=$PREFIX/nvim-bundle
DL=$PREFIX/downloads

log() { printf '\n==> %s\n' "$*"; }

# download <url> <sha256> <file>
download() {
  curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | sha256sum -c --quiet
}

# GitHub's own digest of a release asset: <owner/repo> <tag> <asset>
gh_digest() {
  curl -fsSL --retry 3 ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} \
    "https://api.github.com/repos/$1/releases/tags/$2" |
    python3 -c 'import json,sys; print(next(a["digest"] for a in json.load(sys.stdin)["assets"] if a["name"]==sys.argv[1]).removeprefix("sha256:"))' "$3"
}

rm -rf "$PREFIX"
mkdir -p "$STAGE"/{bin,config,data,state,cache} "$DL"
export XDG_CONFIG_HOME=$STAGE/config XDG_DATA_HOME=$STAGE/data
export XDG_STATE_HOME=$STAGE/state XDG_CACHE_HOME=$STAGE/cache
# init.lua's offline mode: Mason and nvim-treesitter install nothing on their
# own, so only the pinned versions below get in
export NVIM_OFFLINE=1
# Mason builds its Python venvs with whatever python3 comes first: make it the
# system one, which is what the target machine has too
# (a wrapper, not a symlink: venvs record the interpreter they were made with)
mkdir -p "$PREFIX/pybin" && printf '#!/bin/sh\nexec /usr/bin/python3 "$@"\n' >"$PREFIX/pybin/python3"
chmod +x "$PREFIX/pybin/python3"
export PATH=$STAGE/nvim/bin:$PREFIX/pybin:$PATH

log "Neovim $NVIM_VERSION"
download "https://github.com/neovim/neovim/releases/download/$NVIM_VERSION/nvim-linux-x86_64.tar.gz" \
  "$(gh_digest neovim/neovim "$NVIM_VERSION" nvim-linux-x86_64.tar.gz)" "$DL/nvim.tar.gz"
mkdir -p "$STAGE/nvim" && tar -xzf "$DL/nvim.tar.gz" -C "$STAGE/nvim" --strip-components=1
nvim --version | head -1

log "tree-sitter CLI $TREE_SITTER_VERSION (build only)"
download "https://github.com/tree-sitter/tree-sitter/releases/download/$TREE_SITTER_VERSION/tree-sitter-linux-x64.gz" \
  "$(gh_digest tree-sitter/tree-sitter "$TREE_SITTER_VERSION" tree-sitter-linux-x64.gz)" "$DL/tree-sitter.gz"
mkdir -p "$PREFIX/tsbin" && gunzip -c "$DL/tree-sitter.gz" >"$PREFIX/tsbin/tree-sitter"
chmod +x "$PREFIX/tsbin/tree-sitter"
export PATH=$PREFIX/tsbin:$PATH

log "lazygit $LAZYGIT_VERSION"
f=lazygit_${LAZYGIT_VERSION}_linux_x86_64.tar.gz
download "https://github.com/jesseduffield/lazygit/releases/download/v$LAZYGIT_VERSION/$f" \
  "$(gh_digest jesseduffield/lazygit "v$LAZYGIT_VERSION" "$f")" "$DL/lazygit.tar.gz"
tar -xzf "$DL/lazygit.tar.gz" -C "$STAGE/bin" lazygit

log "Config"
mkdir -p "$STAGE/config/nvim"
tar -C "$REPO" --exclude=.git --exclude=.github --exclude=bundle -cf - . | tar -C "$STAGE/config/nvim" -xf -

log "Plugins (lazy-lock.json)"
# init.lua doesn't bootstrap lazy.nvim in offline mode: clone it here, at the
# locked commit, and let it restore the rest
lazy_commit=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["lazy.nvim"]["commit"])' "$REPO/lazy-lock.json")
git clone -q --filter=blob:none https://github.com/folke/lazy.nvim.git "$STAGE/data/nvim/lazy/lazy.nvim"
git -C "$STAGE/data/nvim/lazy/lazy.nvim" checkout -q "$lazy_commit"
# install, then restore: every plugin at its locked commit
nvim --headless '+Lazy! install' +qa
nvim --headless '+Lazy! restore' +qa
n=$(ls "$STAGE/data/nvim/lazy" | wc -l)
want=$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$REPO/lazy-lock.json")
[ "$n" -eq "$want" ] || { echo "only $n of $want plugins installed" >&2; exit 1; }
echo "$n plugins"

log "Tree-sitter parsers"
nvim --headless -c 'lua
  local ok = require("nvim-treesitter").install(vim.g.ts_parsers):wait(900000)
  local have = require("nvim-treesitter.config").get_installed("parsers")
  local missing = vim.tbl_filter(function(l) return not vim.list_contains(have, l) end, vim.g.ts_parsers)
  if #missing > 0 then
    io.stderr:write("missing parsers: " .. table.concat(missing, ", ") .. "\n")
    vim.cmd "cquit 1"
  end' +qa

# mason_install <name> <version>...: install with Mason, fail on any error
mason_install() {
  nvim --headless -c "lua
    local want = { $(printf '{"%s","%s"},' "$@") }
    local reg = require 'mason-registry'
    local done, failed = 0, {}
    reg.refresh(function()
      for _, w in ipairs(want) do
        reg.get_package(w[1]):install({ version = w[2] }, function(ok, err)
          if not ok then failed[#failed + 1] = w[1] .. ': ' .. tostring(err) end
          done = done + 1
        end)
      end
    end)
    vim.wait(1800000, function() return done == #want end, 500)
    if done < #want then failed[#failed + 1] = 'timed out' end
    if #failed > 0 then
      io.stderr:write(table.concat(failed, '\n') .. '\n')
      vim.cmd 'cquit 1'
    end" +qa
}

log "Mason tools (mason-packages.txt)"
mason_install $(grep -v '^#' "$REPO/bundle/mason-packages.txt")

log "jdtls $JDTLS_VERSION (Eclipse milestone)"
f=$(curl -fsSL "https://download.eclipse.org/jdtls/milestones/$JDTLS_VERSION/" |
  grep -oE "jdt-language-server-$JDTLS_VERSION-[0-9]+\.tar\.gz" | head -1)
download "https://download.eclipse.org/jdtls/milestones/$JDTLS_VERSION/$f" \
  "$(curl -fsSL "https://download.eclipse.org/jdtls/milestones/$JDTLS_VERSION/$f.sha256" | cut -c1-64)" "$DL/jdtls.tar.gz"
# Same layout as Mason's jdtls package, which init.lua reads directly
mkdir -p "$STAGE/data/nvim/mason/packages/jdtls"
tar -xzf "$DL/jdtls.tar.gz" -C "$STAGE/data/nvim/mason/packages/jdtls"

log "kotlin-lsp $KOTLIN_LSP_VERSION (separate download)"
mason_install kotlin-lsp "$KOTLIN_LSP_VERSION"
mkdir -p "$PREFIX/kotlin/kotlin-lsp/packages" "$PREFIX/kotlin/kotlin-lsp/bin"
mv "$STAGE/data/nvim/mason/packages/kotlin-lsp" "$PREFIX/kotlin/kotlin-lsp/packages/"
for l in "$STAGE"/data/nvim/mason/bin/*; do
  case $(readlink "$l") in ../packages/kotlin-lsp/*) mv "$l" "$PREFIX/kotlin/kotlin-lsp/bin/" ;; esac
done
rm -rf "$STAGE/data/nvim/mason/share/kotlin-lsp" "$STAGE/data/nvim/mason/opt/kotlin-lsp"

# Mason installs into mason/staging/<pkg> and then moves it, so venv shebangs
# and wrapper scripts can still name the staging path: point them at packages/
grep -rlIF --exclude-dir=.git "$STAGE/data/nvim/mason/staging/" "$STAGE/data/nvim/mason" |
  while read -r f; do sed -i "s#$STAGE/data/nvim/mason/staging/#$STAGE/data/nvim/mason/packages/#g" "$f"; done || true
# venvs must use the system python, which the target has too
grep -q '^home = /usr/bin$' "$STAGE/data/nvim/mason/packages/black/venv/pyvenv.cfg"
"$STAGE/data/nvim/mason/bin/black" --version
"$STAGE/data/nvim/mason/bin/isort" --version | grep -i version

log "Smoke test: start with the bundle offline"
unset NVIM_OFFLINE
touch "$STAGE/data/nvim/offline"
nvim --headless -c 'lua vim.defer_fn(function()
  local m = vim.api.nvim_exec2("messages", { output = true }).output
  if m:find("E%d+:") or m:lower():find("error") then
    io.stderr:write(m .. "\n"); vim.cmd "cquit 1"
  end
  vim.cmd "qa!"
end, 3000)'
rm "$STAGE/data/nvim/offline"

log "Package"
rm -rf "$STAGE/state" "$STAGE/cache" "$STAGE/data/nvim/mason/staging"
cp "$REPO/bundle/install.sh" "$STAGE/"
echo "$PREFIX" >"$STAGE/BUILD_PREFIX"
{
  echo "Built $(date -u +%FT%TZ) from mattford63/nvim $(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo '?')"
  echo "Neovim $NVIM_VERSION, lazygit $LAZYGIT_VERSION, jdtls $JDTLS_VERSION ($f)"
  echo "Needs on the target: Java 21+ (jdtls), Node 22.22.2+ (pyright, ts_ls, eslint, prettier),"
  echo "python3 3.12 at /usr/bin/python3 (black, isort), git (lazygit, gitsigns)"
  echo
  echo "Mason packages:"
  for r in "$STAGE"/data/nvim/mason/packages/*/mason-receipt.json; do
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("  " + d["name"], d["source"]["id"].rsplit("@", 1)[1])' "$r"
  done
  echo
  echo "Plugins:"
  python3 -c 'import json,sys; [print("  %s %s" % (k, v["commit"][:10])) for k, v in sorted(json.load(open(sys.argv[1])).items())]' \
    "$STAGE/config/nvim/lazy-lock.json"
} >"$STAGE/BUILD-INFO.txt"
cat "$STAGE/BUILD-INFO.txt"

tar -C "$PREFIX" -czf "$OUT/nvim-bundle-linux-x86_64.tar.gz" nvim-bundle
cp "$REPO/bundle/install-kotlin-lsp.sh" "$PREFIX/kotlin/kotlin-lsp/install.sh"
echo "$PREFIX" >"$PREFIX/kotlin/kotlin-lsp/BUILD_PREFIX"
tar -C "$PREFIX/kotlin" -czf "$OUT/kotlin-lsp-linux-x86_64.tar.gz" kotlin-lsp
ls -lh "$OUT"
