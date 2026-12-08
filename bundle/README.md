# Offline bundle

Neovim, this config, every plugin (at `lazy-lock.json`), compiled tree-sitter
parsers, the Mason tools in `mason-packages.txt`, jdtls and lazygit, in one
tarball for a Linux x86_64 machine (built on Ubuntu 24.04) that can only
download GitHub release assets.

Build: Actions tab → "Offline bundle" → Run workflow. It publishes a release
`bundle-<date>-<commit>` with:

- `nvim-bundle-linux-x86_64.tar.gz`: the bundle
- `kotlin-lsp-linux-x86_64.tar.gz`: optional, kotlin-lsp (large)

## Install / update

```sh
tar -xzf nvim-bundle-linux-x86_64.tar.gz
nvim-bundle/install.sh
# optional
tar -xzf kotlin-lsp-linux-x86_64.tar.gz
kotlin-lsp/install.sh
```

`install.sh` puts Neovim in `~/.local/opt` (linked as `~/.local/bin/nvim`),
lazygit in `~/.local/bin`, the config in `~/.config/nvim` and the plugins and
tools in `~/.local/share/nvim`; an existing config or data directory is moved
aside to `*.bak-<timestamp>`, never deleted. It then marks the install offline
(`~/.local/share/nvim/offline`): lazy.nvim, Mason and nvim-treesitter install
and update nothing by themselves.

Needs on the machine: Java 21+ (jdtls), Node 22.22.2+ (pyright, ts_ls, eslint,
prettier), python3 3.12 at `/usr/bin/python3` (black, isort; Ubuntu 24.04's),
git. `install.sh` checks them at the end.

## Pinned versions

- Plugins: `lazy-lock.json` (commit it after `:Lazy update`)
- Mason tools: `mason-packages.txt`
- Neovim, tree-sitter CLI, lazygit, jdtls, kotlin-lsp: top of `build.sh`.
  jdtls stays at 1.61.0, the last release that runs on Java 21.
