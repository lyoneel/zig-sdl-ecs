# zig-sdl-ecs

An SDL3 multitouch demo in Zig 0.17. A wireframe cube rotates, twists, and
zooms under your fingers, and the only place simulation state lives is an
[`mr_ecs`](https://codeberg.org/Games-by-Mason/mr_ecs) world. Finger events
arrive as a frame-local command list; nothing else is cached between frames.

> **Main repository**: https://gitlab.com/lyoneel/zig-sdl-ecs.
> If you are reading this on any other host, it is a mirror. Please open issues
> and merge requests on GitLab.

Durable entities are the fingers, one cube, one pair centroid, and one session
entity. This project is an iteration of an earlier test,
[zig-sdl3-on-wayland-multitouch](https://gitlab.com/lyoneel/zig-sdl3-on-wayland-multitouch),
which measured what SDL3 actually delivers for Wayland touch and multitouch.
That probe stays a separate repository and nothing here imports it; what it
settled is taken as settled here, and the cube is rebuilt on top of it.

## What it does

A 1280x720 window draws a shaded wireframe cube, one marker ring per contact, a
line between the active pair, and a small HUD with contact counts and the cube
pose.

| Input | Effect |
|-------|--------|
| One finger, moving | Rotate the cube (yaw and pitch) |
| Two fingers | Twist (roll) about the pair centre and zoom from the distance ratio |
| A third or later finger | Counted and drawn, and it does not move the cube |
| Left mouse button held and moved | Acts as one finger, so a desktop pointer works |
| `Esc`, `q`, or the close button | Quit |

The pinch pair is the two live fingers with the lowest finger id, so the gesture
rule is deterministic rather than dependent on which finger landed first.

## Quick start

Requirements: Zig 0.17.0 or newer, and either a system SDL3 development library
or the vendored SDL that ships with the Zig SDL3 binding.

```sh
git clone https://gitlab.com/lyoneel/zig-sdl-ecs.git
cd zig-sdl-ecs
make build-system            # links the system libSDL3, builds in seconds
zig-out/bin/sdl3-ecs
```

Without a system SDL3, use the vendored build, which compiles SDL from C
sources and takes longer:

```sh
make build
zig-out/bin/sdl3-ecs
```

No Zig on the machine? Fetch a pinned release into a local toolchain directory:

```sh
make fetch-zig
make build ZIG="$HOME/.local/zig/zig-x86_64-linux-0.17.0/zig"
```

Run the tests and the scripted headless check:

```sh
make test
make smoke
```

## Flags

```text
sdl3-ecs [--driver NAME] [--exit-after SEC] [--simulate COUNT] [--log] [-h]
```

| Flag | Meaning |
|------|---------|
| `--driver NAME` | Force a video driver: `wayland`, `x11`, `offscreen`, `dummy`, `evdev` |
| `--exit-after SEC` | Close the app after this many seconds |
| `--simulate COUNT` | Push `COUNT` synthetic contacts (1 to 16) in a spinning pattern; frame 0 is a finger down, later frames are motion |
| `--log` | Print one state line on a frame that began or ended a finger, then a summary at exit |
| `-h`, `--help` | Show usage |

`--driver offscreen` and `--driver dummy` give an invisible window with a
working software renderer. `--driver evdev` reads `/dev/input` directly: it
works without a desktop session, and it grabs the keyboard and mouse while it
runs, so use it for a short scripted run rather than as a default.

```sh
zig-out/bin/sdl3-ecs --driver offscreen --simulate 5 --exit-after 0.3 --log
```

## Architecture

One frame is: poll, apply, exec, gesture, exec, draw. The two `exec` calls are
deliberate. The first publishes finger spawns and point writes, so the gesture
pass reads contacts that already exist. The second publishes the centroid
additions and removals the gesture pass queued, so the draw pass sees them.

| Module | Responsibility | Writes sim state |
|--------|----------------|------------------|
| `src/main.zig` | SDL init, window, renderer, argument parsing, frame loop, counters | Through the modules below |
| `src/sdl_adapt.zig` | SDL finger and mouse events in, world commands out; synthetic contacts for scripted runs | No |
| `src/input.zig` | Frame-local command list applied to the world; finger spawn, move, destroy bookkeeping | Yes, into the command buffer |
| `src/world.zig` | Component types, the `mr_ecs` world, the session, cube, and centroid entities | Yes |
| `src/gesture.zig` | One gesture pass over visible contacts; pose updates and centroid bookkeeping | Yes |
| `src/geom.zig` | Cube projection and contact-ring maths, no SDL and no storage | No |
| `src/draw.zig` | Read the world and render it, including the HUD | No |

Shared state has no resource singleton: the viewport, session counters, and
gesture memory are components on one dedicated session entity. See
`DEVELOPMENT.md` for the command-buffer pattern, the coordinate spaces, and the
Zig 0.17 traps this codebase routes around.

## Pins

| Piece | Pin |
|-------|-----|
| Zig | 0.17.0 minimum (`make fetch-zig` fetches a pinned release) |
| zig-sdl3 | v0.2.5 (`611f56864c7a24a4b0d2c988edd38c0fc96d5be7`) |
| mr_ecs | `75472fade425a7d51fde180087043b2336c1c2f1` (2026-10-18, Zig 0.17). The default-branch tip `c36df232` requires Zig 0.18 and is not the pin |
| SDL | `zig build -fsys=sdl` links the system library. A plain `zig build` uses the vendored SDL that ships with zig-sdl3 v0.2.5 |

## Dependencies

Two direct dependencies, declared in `build.zig.zon`:

| Dependency | Source | License |
|------------|--------|---------|
| `sdl3` | zig-sdl3 v0.2.5, https://codeberg.org/7Games/zig-sdl3 | MIT |
| `mr_ecs` | https://codeberg.org/Games-by-Mason/mr_ecs, pinned commit | MIT |

The vendored SDL path pulls in SDL itself plus its C libraries (SDL, SDL image
support, freetype, harfbuzz, libpng, zlib, and friends), which is 32 fetched
packages in the Zig package cache. Linking the system SDL3 keeps the fetch tree
small. Neither dependency is patched: the application works around the binding's
limitations in its own source instead, which keeps `make build` reproducible on
any machine.

## Smoke run

```sh
make smoke              # or ./scripts/smoke.sh [COUNT]
```

The script builds against the system SDL, runs `--driver offscreen --simulate
COUNT --exit-after 0.3 --log`, and exits non-zero unless the summary reports
`down`, `peak`, `total`, and `simulated` equal to `COUNT`, and no `debug(ecs)`
line reaches stderr. `DRIVER=evdev` switches the driver. Only counters fed by
pushed events are asserted: `keys` and `other` count whatever the desktop did
during the run.

## Logging

`mr_ecs` logs one line per component registration at debug level, which a Debug
build would print before every run. `src/main.zig` gates the `ecs` log scope at
info, so those lines never reach the program output. `--log` controls the app's
own stdout lines only.

## Extending it

The module boundaries are the extension points.

1. Add a component: declare the struct in `src/world.zig`, attach it to an
   entity with `entity.add(&sim.commands, Component, value)`, and read it in the
   system that cares with an iterator view in `src/gesture.zig` or `src/draw.zig`.
2. Add a system: write a function that takes `*world.World`, iterates the view
   it needs, and mutates only through the command buffer. Call it between the
   two `sim.exec()` calls in `src/main.zig`.
3. Add an input source: translate the new event into an `input.Command` in
   `src/sdl_adapt.zig`. `src/input.zig` needs no change, because it consumes
   commands, not SDL events.
4. Change the gesture rule: the pair selection lives in `src/gesture.zig` and
   the id sort in `lessId`; the pair contract is the `Pair` component in
   `src/world.zig`.

Every one of those changes has a unit test to match. `make test` runs them; add
a case for each new behaviour, and a smoke assertion when the change is about
the end-to-end input path.

## Troubleshooting

| Symptom | Cause and fix |
|---------|---------------|
| `video init failed`, with a hint about a desktop session | A window needs a Wayland or X11 session. Use `--driver offscreen`, `--driver dummy`, or `--driver evdev` for a scripted run |
| Keyboard and mouse stop responding while the app runs | The `evdev` driver grabs devices exclusively. Quit the app; use that driver only for short runs |
| Cube markers draw offset from the touches | Touch coordinates are normalised to the window, the renderer works in device pixels, and a scaled display makes the two differ. Contacts are converted with the renderer output size on purpose |
| HUD lines overprint each other | SDL debug text is one line per call and advances only `x`, so multi-line HUD output is one call per line |
| Build fails on `zig build -Dsystem-sdl` | The flag is a Zig system integration option: `zig build -fsys=sdl` |

## License

MIT, see `LICENSE`.
