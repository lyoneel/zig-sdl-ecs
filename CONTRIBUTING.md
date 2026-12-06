# Contributing

Thanks for taking an interest. This file covers setup, style, testing, and the
merge-request process. The README is authoritative for what the application
does; `DEVELOPMENT.md` is the reference for module boundaries and the traps in
this toolchain.

## Development setup

Requirements:

1. Zig 0.17.0 or newer. The pinned build in `build.zig.zon` sets
   `minimum_zig_version` to 0.17.0.
2. Either a system SDL3 development library, or a C toolchain for the vendored
   SDL build.

Fetch a pinned compiler if the host has none:

```sh
make fetch-zig                       # installs under $HOME/.local/zig by default
make build ZIG="$HOME/.local/zig/zig-x86_64-linux-0.17.0/zig"
```

Build and run:

| Target | Command | Notes |
|--------|---------|-------|
| System SDL | `make build-system` | Links `libSDL3`, builds in seconds, and is what the smoke script uses |
| Vendored SDL | `make build` | Compiles SDL from C sources, slower, static, no system dependency |
| Run | `make run ARGS="--log"` | Passes `ARGS` through to the binary |
| Tests | `make test` | Runs every `test` block in `src/` |
| Smoke | `make smoke` | Headless scripted run with counter assertions |
| Toolchain | `make fetch-zig` | Downloads and unpacks the pinned Zig release |

Every Makefile target takes `ZIG=` so a non-default compiler can be used
without editing the file. `ZIG_DIR=` moves the fetched toolchain.

## Code style

- Format with `zig fmt`; the standard formatter is the only style authority.
- Module files are lowercase with underscores, one responsibility per file, and
  the file's first line is a `//!` comment that states that responsibility. The
  write-ownership comment on each module header is not decoration: it tells you
  where simulation state may change.
- `snake_case` for functions and variables, `PascalCase` for types and
  constants of type, `SCREAMING_SNAKE` is not used here.
- Line width stays near 100 columns. Prefer an early `return` to nested blocks.
- Comments explain why, not what. A comment that names a trap and its fix is
  welcome; a comment that restates the code is not.
- No dependency patching. When a dependency is broken or missing a feature, the
  workaround lives in this repository's source, and the reason goes in
  `DEVELOPMENT.md`.
- Errors: return Zig errors, and print a hint the reader can act on when the
  failure is environmental (missing session, missing device). See the video init
  path in `src/main.zig` for the pattern.
- Logging: application output goes through the stdout writer, never through
  `std.log`, so the log scope gates stay meaningful.

## Repository layout

```text
build.zig            build graph, run and test steps
build.zig.zon        pins, dependencies, packaged paths
Makefile             the only entry point for build, test, smoke, run
scripts/smoke.sh     headless scripted run with assertions
src/main.zig         entry point, frame loop, HUD counters
src/world.zig        components and the ECS world
src/input.zig        frame-local command list
src/gesture.zig      gesture pass
src/sdl_adapt.zig    SDL event translation
src/geom.zig         projection and ring maths
src/draw.zig         renderer and HUD text
```

`zig-out`, `.zig-cache`, and `zig-pkg` are build products and are never
committed.

## Testing

Unit tests live next to the code they cover, at the bottom of each module. Run
them with `make test`.

Rules that keep the test suite honest:

1. Every `test` block gets a descriptive name. `test "a repeated begin does not
   count a second finger"` is a specification; `test "input"` is not.
2. A bug fix ships with a regression test that fails on the pre-fix code and
   passes on the fixed code, committed together with the fix.
3. Tests in a module are only run when the module is reachable from the wired
   test module. `src/main.zig` re-exports every tested file in a bare `test {}`
   block; add the new file there, or `zig build test` silently skips it.
4. `zig test` compiles with the default `std.options`, so a `std_options` log
   gate is invisible to unit tests. Assert the declared value in the unit test
   and the runtime effect in `scripts/smoke.sh`.
5. Anything about the end-to-end input path belongs in the smoke script, which
   runs the real binary and greps its output.

Current coverage: 22 test blocks across 7 modules, covering world init, pose
clamping, SDL event translation, mouse-as-finger handling, contact bookkeeping
across a single command buffer, gesture maths, projection, ring geometry, the
colour palette, and the HUD text path. There is no line-coverage report wired
up; `zig build test` with `--test-random-seed` and a named subset is the way to
debug a failure.

## Git workflow

- `master` holds the releasable line. Keep it building and passing `make test`
  and `make smoke`.
- Branch locally as `topic-short-name`, keep the change small, and open a merge
  request against `master`.
- Commit messages follow the Conventional Commits shape this history already
  uses: `feat:`, `fix:`, `test:`, `docs:`, `build:`, `chore:`, `refactor:`. The
  subject states the outcome, not the file touched. "fix: keep library
  registration logs out of the program output" beats "fix: main.zig log level".
- One logical change per commit. Rebase a branch on `master` before the merge
  request rather than merging `master` into it.
- Never rewrite a published branch.

### Merge request process

1. The description states the problem, the approach, and the tradeoff if more
   than one approach was reasonable.
2. Link the issue when there is one.
3. Include the test evidence: the target you ran and its output line, such as
   the smoke summary.
4. Update `CHANGELOG.md` in the same change when the change is user visible.
5. A merge request that changes behaviour without a test needs an explicit note
   in the description explaining why.

### Review checklist

- Does the change respect the write-ownership table? `src/draw.zig` and
  `src/geom.zig` must not write simulation state.
- Are the two `sim.exec()` calls in the frame loop still in the right places?
- Are the pins in `build.zig.zon` untouched unless the change is about a pin?
- Is `make test` and `make smoke` green?
- Does `make build` (vendored SDL) still work, not only `make build-system`?
- Does the change add a Zig 0.17 trap worth recording in `DEVELOPMENT.md`?

## Onboarding tour

Read in this order: `src/world.zig` for the component vocabulary, then
`src/input.zig` for the command pattern, then `src/gesture.zig` for the pair
rule, then `src/main.zig` for the frame order. `src/sdl_adapt.zig` last, because
it is the only module that knows SDL exists.

Good first changes:

1. Add a HUD line through `hudText` in `src/draw.zig`, with a test for the
   overflow error.
2. Add a contact-cancel counter to the summary line, and extend the smoke script
   to assert it.
3. Give the third and later finger a distinct marker colour, which exercises the
   palette in `src/draw.zig` and its test.

## Reporting problems

Open an issue with the exact command line, the driver in use (`--driver`, and
what SDL reported), the Zig version from `zig version`, and the full output. A
`--log` run with `--simulate N` is the smallest reproducible case for an input
problem, because it needs no hardware.

## License

By contributing, you agree that your contributions are submitted under the MIT
license that covers this project.
