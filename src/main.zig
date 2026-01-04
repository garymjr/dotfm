const std = @import("std");

const Config = struct {
    allocator: std.mem.Allocator,
    mappings: std.StringHashMap([]const u8),

    fn init(allocator: std.mem.Allocator) Config {
        return Config{
            .allocator = allocator,
            .mappings = std.StringHashMap([]const u8).init(allocator),
        };
    }

    fn deinit(self: *Config) void {
        var iter = self.mappings.iterator();
        while (iter.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(entry.value_ptr.*);
        }
        self.mappings.deinit();
    }
};

const Command = enum { link, status, help };

fn expandTilde(allocator: std.mem.Allocator, path: []const u8) ![]const u8 {
    if (path.len == 0) return path;
    if (path[0] != '~') return try allocator.dupe(u8, path);

    const home = std.posix.getenv("HOME") orelse return error.HomeDirNotSet;
    if (path.len == 1) return try allocator.dupe(u8, home);

    return try std.fs.path.join(allocator, &[_][]const u8{ home, path[1..] });
}

fn parseArgs(allocator: std.mem.Allocator) !struct { command: Command, config_file: ?[]const u8, force: bool } {
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        return .{ .command = .help, .config_file = null, .force = false };
    }

    var cmd: ?Command = null;
    var config_file: ?[]const u8 = null;
    var force: bool = false;
    var arg_idx: usize = 1;

    while (arg_idx < args.len) {
        const arg = args[arg_idx];
        arg_idx += 1;

        if (std.mem.eql(u8, arg, "-f") or std.mem.eql(u8, arg, "--file")) {
            if (arg_idx >= args.len) return error.MissingConfigPath;
            config_file = try allocator.dupe(u8, args[arg_idx]);
            arg_idx += 1;
        } else if (std.mem.eql(u8, arg, "--force")) {
            force = true;
        } else if (cmd == null) {
            cmd = std.meta.stringToEnum(Command, arg) orelse return .{ .command = .help, .config_file = null, .force = false };
        } else {
            return .{ .command = .help, .config_file = null, .force = false };
        }
    }

    return .{ .command = cmd orelse .help, .config_file = config_file, .force = force };
}

fn findConfigFile(allocator: std.mem.Allocator) ![]const u8 {
    var search_path = try std.fs.cwd().realpathAlloc(allocator, ".");

    while (true) {
        const config_path = try std.fs.path.join(allocator, &.{ search_path, "dotfm.toml" });

        if (std.fs.accessAbsolute(config_path, .{})) |_| {
            allocator.free(search_path);
            return config_path;
        } else |_| {
            allocator.free(config_path);
        }

        const parent = std.fs.path.dirname(search_path) orelse {
            allocator.free(search_path);
            return error.ConfigNotFound;
        };
        const new_path = try allocator.dupe(u8, parent);
        allocator.free(search_path);
        search_path = new_path;
    }
}

fn loadConfig(allocator: std.mem.Allocator, config_path: []const u8) !Config {
    const file = try std.fs.cwd().openFile(config_path, .{});
    defer file.close();

    const content = try file.readToEndAlloc(allocator, 1024 * 1024);
    defer allocator.free(content);

    var config = Config.init(allocator);
    var current_dest: ?[]const u8 = null;

    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, &std.ascii.whitespace);

        if (trimmed.len == 0 or trimmed[0] == '#') continue;

        if (trimmed[0] == '[') {
            if (current_dest) |prev| allocator.free(prev);
            if (trimmed[trimmed.len - 1] != ']') continue;
            const dest = std.mem.trim(u8, trimmed[1 .. trimmed.len - 1], &std.ascii.whitespace);
            current_dest = try unquoteString(allocator, dest);
        } else if (current_dest) |dest| {
            const eq_pos = std.mem.indexOfScalar(u8, trimmed, '=') orelse continue;
            const key = std.mem.trim(u8, trimmed[0..eq_pos], &std.ascii.whitespace);
            const value = std.mem.trim(u8, trimmed[eq_pos + 1 ..], &std.ascii.whitespace);

            if (std.mem.eql(u8, key, "path")) {
                const unquoted = try unquoteString(allocator, value);
                errdefer allocator.free(unquoted);
                const dest_copy = try allocator.dupe(u8, dest);
                errdefer allocator.free(dest_copy);
                try config.mappings.put(unquoted, dest_copy);
            }
        }
    }

    if (current_dest) |dest| allocator.free(dest);

    return config;
}

fn unquoteString(allocator: std.mem.Allocator, s: []const u8) ![]const u8 {
    if (s.len >= 2 and ((s[0] == '"' and s[s.len - 1] == '"') or (s[0] == '\'' and s[s.len - 1] == '\''))) {
        return try allocator.dupe(u8, s[1 .. s.len - 1]);
    }
    return try allocator.dupe(u8, s);
}

fn isCorrectLink(allocator: std.mem.Allocator, dest_path: []const u8, expected_src: []const u8) !bool {
    // Try to read the symlink - if it fails, it's not a symlink
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const link_target = std.fs.cwd().readLink(dest_path, &buffer) catch {
        return false;
    };

    // Normalize expected_src to absolute path
    const abs_expected = if (std.fs.path.isAbsolute(expected_src))
        try allocator.dupe(u8, expected_src)
    else blk: {
        const cwd = try std.fs.cwd().realpathAlloc(allocator, ".");
        break :blk try std.fs.path.join(allocator, &.{ cwd, expected_src });
    };
    defer allocator.free(abs_expected);

    // Normalize link_target to absolute path
    const abs_target = if (std.fs.path.isAbsolute(link_target))
        try allocator.dupe(u8, link_target)
    else blk: {
        const dest_dir = std.fs.path.dirname(dest_path) orelse "/";
        break :blk try std.fs.path.join(allocator, &.{ dest_dir, link_target });
    };
    defer allocator.free(abs_target);

    return std.mem.eql(u8, abs_expected, abs_target);
}

fn cmdLink(allocator: std.mem.Allocator, config: *Config, force: bool) !void {
    const cwd = try std.fs.cwd().realpathAlloc(allocator, ".");
    defer allocator.free(cwd);

    var iter = config.mappings.iterator();
    while (iter.next()) |entry| {
        const src_path = try std.fs.path.join(allocator, &.{ cwd, entry.key_ptr.* });
        defer allocator.free(src_path);

        const dest_path = try expandTilde(allocator, entry.value_ptr.*);
        defer allocator.free(dest_path);

        const dest_dir = std.fs.path.dirname(dest_path) orelse ".";
        try std.fs.cwd().makePath(dest_dir);

        // Check if already correctly linked
        const correctly_linked = isCorrectLink(allocator, dest_path, src_path) catch false;

        if (correctly_linked) {
            // Already correctly linked, skip silently
            continue;
        }

        // File exists but is not correctly linked
        if (std.fs.cwd().access(dest_path, .{})) |_| {
            if (!force) {
                std.debug.print("Warning: {s} already exists (use --force to overwrite)\n", .{dest_path});
                continue;
            }
            std.fs.cwd().deleteFile(dest_path) catch |err| {
                if (err == error.IsDir) {
                    std.fs.cwd().deleteTree(dest_path) catch |tree_err| {
                        std.debug.print("Error removing existing {s}: {}\n", .{ dest_path, tree_err });
                        continue;
                    };
                } else {
                    std.debug.print("Error removing existing {s}: {}\n", .{ dest_path, err });
                    continue;
                }
            };
        } else |_| {}

        if (std.fs.cwd().symLink(src_path, dest_path, .{})) {
            std.debug.print("Linked: {s} -> {s}\n", .{ entry.key_ptr.*, dest_path });
        } else |err| {
            if (err == error.PathAlreadyExists) {
                std.debug.print("Already linked: {s} -> {s}\n", .{ entry.key_ptr.*, dest_path });
            } else {
                std.debug.print("Error linking {s} -> {s}: {}\n", .{ src_path, dest_path, err });
            }
        }
    }
}

fn cmdStatus(allocator: std.mem.Allocator, config: *Config) !void {
    const cwd = try std.fs.cwd().realpathAlloc(allocator, ".");
    defer allocator.free(cwd);

    var missing: usize = 0;
    var incorrect: usize = 0;
    var iter = config.mappings.iterator();
    while (iter.next()) |entry| {
        const src_path = try std.fs.path.join(allocator, &.{ cwd, entry.key_ptr.* });
        defer allocator.free(src_path);

        const dest_path = try expandTilde(allocator, entry.value_ptr.*);
        defer allocator.free(dest_path);

        const correctly_linked = isCorrectLink(allocator, dest_path, src_path) catch false;

        if (!correctly_linked) {
            // Check if file exists at all
            _ = std.fs.cwd().statFile(dest_path) catch {
                missing += 1;
                std.debug.print("MISSING: {s} -> {s}\n", .{ entry.key_ptr.*, dest_path });
                continue;
            };

            incorrect += 1;

            // Check if it's a symlink but pointing to wrong target
            var buffer: [std.fs.max_path_bytes]u8 = undefined;
            if (std.fs.cwd().readLink(dest_path, &buffer)) |link_target| {
                std.debug.print("INCORRECT: {s} -> {s}\n  (points to: {s})\n", .{ entry.key_ptr.*, dest_path, link_target });
            } else |_| {
                std.debug.print("INCORRECT: {s} -> {s}\n  (not a symlink)\n", .{ entry.key_ptr.*, dest_path });
            }
        } else {
            std.debug.print("OK: {s} -> {s}\n", .{ entry.key_ptr.*, dest_path });
        }
    }

    if (missing > 0 or incorrect > 0) {
        std.debug.print("\n{d} missing, {d} incorrect\n", .{ missing, incorrect });
    } else {
        std.debug.print("All links correct\n", .{});
    }
}

fn cmdHelp() !void {
    std.debug.print(
        \\dotfm - dotfile manager
        \\
        \\Usage: dotfm [-f <config>] <command>
        \\
        \\Options:
        \\  -f, --file <config>  Specify config file (default: dotfm.toml)
        \\  --force              Force overwrite existing links
        \\
        \\Commands:
        \\  link    Create symbolic links from config
        \\  status  Check status of all links
        \\  help    Show this help
        \\
    , .{});
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const result = try parseArgs(allocator);
    defer {
        if (result.config_file) |f| allocator.free(f);
    }

    var config_path = result.config_file;
    defer if (result.config_file == null and config_path != null) allocator.free(config_path.?);

    if (config_path == null) {
        config_path = findConfigFile(allocator) catch |err| {
            if (err == error.ConfigNotFound) {
                std.debug.print("Error: dotfm.toml not found\n", .{});
                std.debug.print("Use -f <path> to specify a config file\n", .{});
                std.process.exit(1);
            }
            return err;
        };
    }

    switch (result.command) {
        .help => try cmdHelp(),
        .link => {
            var config = try loadConfig(allocator, config_path.?);
            defer config.deinit();
            try cmdLink(allocator, &config, result.force);
        },
        .status => {
            var config = try loadConfig(allocator, config_path.?);
            defer config.deinit();
            try cmdStatus(allocator, &config);
        },
    }
}
