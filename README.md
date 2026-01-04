# dotfm

dotfile manager written in Zig.

## Features

- `link` — create symbolic links from config
- `status` — show missing/OK links
- TOML-based configuration
- Supports `~` for home directory expansion

## Config Format

`dotfm.toml` uses TOML with header-based sections:

```toml
[destination_path]
path = "local_file_or_dir"
```

Example:

```toml
["~/.config/nvim"]
path = "nvim/nvim"

["~/.vimrc"]
path = "vim/vimrc"

["~/.zshrc"]
path = "zsh/zshrc"
```

## Build

```bash
zig build
```

Binary output: `./zig-out/bin/dotfm`

## Usage

```bash
# Show help
./zig-out/bin/dotfm help

# Create symbolic links (searches for dotfm.toml in current dir and upwards)
./zig-out/bin/dotfm link

# Force overwrite existing links
./zig-out/bin/dotfm --force link

# Check link status
./zig-out/bin/dotfm status

# Use specific config file
./zig-out/bin/dotfm -f /path/to/config.toml link
./zig-out/bin/dotfm --file /path/to/config.toml status
```

## Project Structure

- `dotfm.toml` — config file (optional quotes around paths)
- `src/` — Zig source code
- `zig-out/bin/dotfm` — compiled binary
