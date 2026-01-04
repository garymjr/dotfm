# AGENTS.MD

dotfm - Zig dotfile manager.

## Commands

```bash
just              # Build + install
just build        # Build
just run          # Build + run
just test         # All tests
just test-file <file>  # Test single file
just install      # Install to ~/.local/bin
just clean        # Clean artifacts
```

## Style

### Naming

- Functions/vars: `camelCase`
- Types/enums: `PascalCase`
- Files: `lowercase.zig`

### Memory

- Pass allocator through call chain
- Always pair alloc with `defer free`
- Pattern: `const x = try alloc(...); defer allocator.free(x);`

### Errors

- Use `try` for propagation
- Use `catch |err|` for handling
- Define inline: `error.ExampleName`

### Strings

- Type: `[]const u8`
- Duplicate: `try allocator.dupe(u8, s); defer allocator.free(dup);`
- Join: `try std.fs.path.join(allocator, &.{a, b}); defer allocator.free(result);`

### Testing

```zig
test "description" {
    try std.testing.expect(condition);
}
```

## Architecture

```
src/main.zig   # CLI entry point
src/root.zig   # Library module
build.zig      # Build config
```

### Config Struct

```zig
const Config = struct {
    allocator: std.mem.Allocator,
    mappings: std.StringHashMap([]const u8),
    fn init(allocator) Config
    fn deinit(self: *Config) void
};
```

### Command Enum

```zig
const Command = enum { link, status, help };
```

### Data Flow

1. `parseArgs()` → parse CLI args
2. `findConfigFile()` → search up for dotfm.toml
3. `loadConfig()` → parse TOML
4. `cmd{Link|Status|Help}()` → execute

## Patterns

### Path Handling

```zig
const cwd = try std.fs.cwd().realpathAlloc(allocator, ".");
defer allocator.free(cwd);
const full = try std.fs.path.join(allocator, &.{base, rel});
defer allocator.free(full);
```

### HashMap Iteration

```zig
var iter = map.iterator();
while (iter.next()) |entry| {
    // entry.key_ptr.*, entry.value_ptr.*
}
```

### Files

```zig
const file = try std.fs.cwd().openFile(path, .{});
defer file.close();
const content = try file.readToEndAlloc(allocator, max);
defer allocator.free(content);
```

## Extensions

### Add Command

1. Add to `Command` enum
2. Add `switch` case in `main()`
3. Implement `cmd{Name}(allocator, config) !void`
4. Update `cmdHelp()`

## Dependencies

- Zig std lib only
- Min Zig: 0.15.2
