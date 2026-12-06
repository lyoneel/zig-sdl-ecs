# Development reference

Internal guide for anyone working inside this repository. The README is
authoritative for behaviour, flags, pins, and dependencies; this file covers the
invariants, the ECS pattern the code relies on, the toolchain traps that shaped
it, and where a change belongs.

## Invariants

1. `src/world.zig` is the only simulation store. No module keeps state between
   frames outside an `mr_ecs` entity.
2. Only three modules write simulation state: `src/input.zig`,
   `src/gesture.zig`, and `src/world.zig` itself. `src/main.zig` writes the
   viewport through the session entity and nothing else. `src/draw.zig` and
   `src/geom.zig` are read-only with respect to the world.
3. Frame order is poll, apply, exec, gesture, exec, draw. Reordering the two
   `sim.exec()` calls breaks the visibility contract: the gesture pass must see
   contacts published by the apply step, and the draw pass must see the centroid
   changes queued by the gesture pass.
4. Finger ids are the identity of a contact, and `src/sdl_adapt.zig` maps the
   left mouse button to one stable id so the pointer is an ordinary finger to
   every other module.
5. Nothing patches a dependency. A dependency limitation is worked around in
   this repository, and the workaround is recorded here.

## The ECS pattern

`mr_ecs` has no resource map, so global state is components on three reserved
entities created once in `World.init`: `session` (viewport, session counters,
gesture memory), `cube` (marker and pose), and `centroid` (pair marker, point,
pair contract).

The command buffer is the only mutation path:

```zig
const entity = mr_ecs.Entity.reserve(&sim.commands);
_ = entity.add(&sim.commands, world.Finger, .{ .id = id });
sim.exec();                                  // now visible to iterators
```

Three consequences the code depends on:

1. A reserved entity is invisible to iterators until the next `exec`. Reads in
   the same frame must go through the world's own bookkeeping, which is what
   `World.queued`, `World.ended_ids`, and `World.queued_ends` are for.
2. `World.liveCount()` is visible entities, plus reserved-but-uncommitted
   spawns, minus ends queued in the same buffer. That formula is what makes the
   16-contact cap, the peak counter, and the "an ended finger can begin again
   before exec" test behave.
3. A destroy of an entity that has not been committed yet is legal and is the
   down-then-up-in-one-frame case. `input.end` handles it by finding the queued
   slot and destroying the reserved entity instead of searching the visible set.

`find` in `src/input.zig` resolves a contact in this order: queued spawn, then
already-ended (no match), then visible entity. A queued rebirth wins over a
visible entity already queued for destruction, which keeps the pair selection
stable when a finger lifts and lands inside one frame.

## Coordinate spaces

Three spaces meet in a touch app, and the conversions are deliberate.

| Space | Source | Used by |
|-------|--------|---------|
| Normalised 0 to 1 window coordinates | SDL finger events | translation only, in `src/sdl_adapt.zig` |
| Logical window pixels | `Window.getSize()` | mouse scale factor only |
| Renderer device pixels | `Renderer.getOutputSize()` | every stored point and every draw call |

A window with `.high_pixel_density` reports a logical size that differs from the
renderer output size by the display scale. Finger coordinates are multiplied by
the renderer size, and mouse coordinates by `mouseScale`, which is the ratio of
the two. Mixing the spaces is the usual cause of an offset contact ring.

Touch coordinates are unclamped: a drag that leaves the window reports values
outside 0 to 1 on purpose, and the ring simply draws off-screen.

## Logging gates

`mr_ecs` logs one `debug(ecs): register comp:` line per component at first use,
and Zig's default log level is debug in a Debug build, so an ungated build prints
several lines before the application says anything. The gate lives in
`src/main.zig`:

```zig
pub const std_options: std.Options = .{
    .log_scope_levels = &.{.{ .scope = .ecs, .level = .info }},
};
```

Two facts about that gate:

1. `zig test` compiles the module graph with the default `std.options`, so the
   gate's runtime effect is not observable from a unit test. The unit test in
   `src/main.zig` asserts the declared level through `inline for`; the runtime
   effect is asserted by `scripts/smoke.sh`, which greps stderr for
   `debug(ecs)` and fails when it appears.
2. Application output never uses `std.log`. It writes through the buffered
   stdout writer from `std.process.Init`, which must be flushed before exit and
   after each state line, because a process killed by a timeout loses buffered
   output.

## Test wiring

`build.zig` wires exactly one test module: `addTest(.{ .root_module =
exe.root_module })`. A test block in a file that the root module never reaches
is silently skipped. `src/main.zig` therefore re-exports every tested file:

```zig
test {
    _ = @import("geom.zig");
    _ = @import("world.zig");
    // and the rest
}
```

Adding a module with tests means adding it to that list, then confirming
`make test` actually runs the new block.

`scripts/smoke.sh` is the process-level test. It builds against the system SDL,
runs the binary headless with `--simulate`, and asserts the counters in the
summary line plus the absence of dependency log noise. Its exit status is the
result; `DRIVER=evdev` swaps the driver. It only asserts counters that pushed
events feed, since ambient desktop input can raise `keys` and `other`.

## Toolchain traps

The traps that shaped this codebase, restated as working rules.

### Zig 0.17

- The entry point takes a process context: `pub fn main(init: std.process.Init)
  !void`, with `init.io`, `init.gpa`, `init.arena`, and `init.minimal.args`.
  Arguments come from `std.process.Args.iterate`.
- `std.fmt.bufPrintZ` is gone. Use `std.mem.printSentinel(buffer, fmt, args, 0)`,
  which returns a sentinel slice; that is what `hudText` in `src/draw.zig` calls.
- `==` is not allowed on `extern struct` values, which is what SDL finger and
  touch ids are. Compare the `.value` field.
- A struct literal overrides only the listed fields, so a test pose such as
  `Pose{ .yaw = ... }` silently keeps the default `pitch`. Set every field the
  test depends on.
- Comptime float division is strict: write `std.math.pi / 2.0`, not
  `std.math.pi / 2`.
- `std.testing.expectNotEqual` does not exist; write `expect(a != b)`.
- Changing `.name` in `build.zig.zon` invalidates the fingerprint. Delete the
  field, run `zig build`, and paste the suggested value back in.

### zig-sdl3 v0.2.5

- The formatting helpers do not compile on Zig 0.17.1: they call
  `BufferFirstAllocator.get()`, which Zig renamed to `.allocator()`. Any call to
  `renderDebugTextFormat` fails at analysis inside the dependency. Format into a
  sentinel buffer and call the non-formatting variant, which is the shape of
  `debugText` in `src/draw.zig`.
- The system library switch is a Zig system integration option:
  `zig build -fsys=sdl`, not `-Dsystem-sdl`. `zig build --help` lists it.
- Do not link the SDL artifact by hand; `artifact("SDL3")` panics with an
  ambiguous artifact name because the package exposes a variant with a similar
  name. The module carries its own link instructions.
- The 2D renderer has no circle primitive. A contact ring is `renderLines` over a
  closed point loop with the first point repeated, built once per frame by
  `ringPoints` in `src/geom.zig`.
- Debug text is one line, advances only `x`, and uses the current draw colour, so
  a multi-line HUD is one call per line with the colour set first.
- SDL also copies touch and pen input into mouse events. `isRealMouse` drops the
  synthesised ones, otherwise a real finger counts as a finger and as a mouse.
- SDL3 dropped touch device added and removed events. This app does not track
  hotplug; a probe that must watch devices polls the device list and diffs the
  count.
- SDL's pinch gestures may not arrive at all on some backends, which is why the
  twist and zoom here are computed from two contacts rather than read from
  `pinch_begin` events.

### mr_ecs

- The default branch targets a newer Zig than the pin. The pin in
  `build.zig.zon` is a commit, not a branch, and it is the only thing that keeps
  the 0.17 build green. Check the commit when updating.
- Component registration logs at debug level; see the logging gate above.
- There is no resource singleton; shared state is components on one entity.

## Dependency pinning

`build.zig.zon` carries an exact commit for each dependency, and the version
string in the hash line is part of the pin. To move a pin: change the URL, run
`zig fetch` for the new commit, paste the returned hash, run `make build`,
`make test`, and `make smoke`, and record the reason in the commit subject.
Never move both pins in one commit; when the build breaks, only one variable
changed.

## Adding things

| Change | Where |
|--------|-------|
| New component | Declare in `src/world.zig`, attach where it is created, read in the system that needs it |
| New system | A function taking `*world.World` and an iterator view, called between the two `sim.exec()` calls in `src/main.zig` |
| New input source | Produce an `input.Command` in `src/sdl_adapt.zig`; `src/input.zig` stays SDL-agnostic |
| New gesture rule | `src/gesture.zig`, keeping the `Pair` contract as the hand-off to `src/draw.zig` |
| New HUD line | `debugText` in `src/draw.zig`, one call per line, with `hudText` for formatting |
| New flag | Parse in `src/main.zig`, keep the flag set small, and update `usage` and the README flag table |

## Things not to do

- Do not keep a finger list, a pose cache, or an allocator-owned side table
  outside the world. That is the second source of truth this project exists to
  avoid.
- Do not call `sim.exec()` from inside `src/input.zig` or `src/gesture.zig`; the
  frame owns the publish points.
- Do not add a rendering dependency for primitives the 2D renderer lacks. Draw
  them from lines.
- Do not read `/dev/input` or talk to the compositor directly. The supported
  escape hatches are SDL's own drivers through `--driver`.
