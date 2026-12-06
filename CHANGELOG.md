# Changelog

All notable changes to this project are documented here. The format groups
changes by commit type and follows a keep-a-changelog style. This project uses
semantic versioning, and the version lives in `build.zig.zon`.

## 0.1.0 - 2026-12-06

First public release. A Zig 0.17 SDL3 application that draws a wireframe cube
driven only by multitouch contacts, with an `mr_ecs` world as the single store
of simulation state.

### Features

- Keep the SDL3 touch cube in one `mr_ecs` world: fingers, cube pose, pair
  centroid, viewport, and session counters are components on entities, and
  `src/world.zig` is the only simulation store (`c23b4b0`).
- Treat the left mouse button as one finger under a stable id, so a desktop
  pointer can drag the cube without a touchscreen, and drop mouse events that
  SDL synthesises from touch or pen so a real finger never counts twice
  (`0c321a3`).
- Frame pipeline: poll SDL events, translate them into frame-local commands,
  apply the commands to the world, run one gesture pass, then draw. Fingers are
  capped at 16 live contacts, each with its own point, previous point, and
  colour index.
- Gesture rules: one contact rotates the cube, the two lowest contact ids twist
  and zoom it, and a third or later contact is counted and drawn but does not
  drive the pose.
- Command-line surface: `--driver`, `--exit-after`, `--simulate`, `--log`, and
  `-h`, which makes the same binary usable headless in scripts.

### Fixes

- Keep library registration logs out of the program output by gating the `ecs`
  log scope at info in the application root source file (`780079b`).

### Build

- Fetch a pinned Zig release into a local toolchain directory through
  `make fetch-zig`, so the build does not depend on whatever compiler the host
  happens to carry (`fe3e4fa`).
- Add a headless smoke run, `make smoke`, that asserts the contact counters and
  the log gate end to end (`02bc683`).

### Tests

- Cover the cube shading, the contact colour palette, and the HUD text path
  (`0793a01`). Unit tests cover world init, pose clamping, event translation,
  contact bookkeeping, gesture maths, projection, and ring geometry.

### Documentation

- Record the mouse path, the smoke run, and the log gate in the README
  (`936bd6b`).
- Add the contributor guide, this changelog, and the developer reference for
  module boundaries, the ECS command-buffer pattern, and the Zig 0.17 traps
  that this codebase routes around.

### Release statistics

| Measure | Value |
|---------|-------|
| Zig source lines | 1244 across 7 modules |
| Unit test blocks | 22 |
| Direct dependencies | 2 (`sdl3`, `mr_ecs`) |
| Fetched packages, vendored SDL path | 32 |
| License | MIT |

## Notes

- This project is an iteration of [zig-sdl3-on-wayland-multitouch](https://gitlab.com/lyoneel/zig-sdl3-on-wayland-multitouch),
  which measured what SDL3 delivers for Wayland touch and multitouch. The probe
  and its findings stay in that repository.
- Development notes about compiler and dependency friction are kept outside the
  published repository; the working rules they encode live in
  `DEVELOPMENT.md`.
