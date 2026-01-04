default: build install

build:
    zig build

test:
    zig build test

test-file file:
    zig test src/{{file}}.zig

run:
    zig build run

install: build
    mkdir -p ~/.local/bin
    cp zig-out/bin/dotfm ~/.local/bin/dotfm

clean:
    rm -rf zig-out zig-cache
