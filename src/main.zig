//! SDL3 window and finger source. The sim state lives in the mr_ecs world.

const std = @import("std");
const sdl3 = @import("sdl3");

const draw = @import("draw.zig");
const gesture = @import("gesture.zig");
const input = @import("input.zig");
const sdl_adapt = @import("sdl_adapt.zig");
const world = @import("world.zig");

const Writer = *std.Io.Writer;

/// mr_ecs logs one line per component registration at debug level, and a debug
/// build would print those before every run. The app writes its own lines
/// through the stdout writer, so the ecs scope stays at info.
pub const std_options: std.Options = .{
    .log_scope_levels = &.{.{ .scope = .ecs, .level = .info }},
};

const Options = struct {
    video_driver: ?[:0]const u8 = null,
    exit_after: f64 = 0,
    log_state: bool = false,
    simulate: usize = 0,
};

const Counts = struct {
    finger_down: usize = 0,
    finger_motion: usize = 0,
    finger_up: usize = 0,
    finger_canceled: usize = 0,
    key: usize = 0,
    other: usize = 0,
};

pub fn main(init: std.process.Init) !void {
    var buffer: [16384]u8 = undefined;
    var file_writer = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &file_writer.interface;

    var options = Options{};
    var args = std.process.Args.iterate(init.minimal.args);
    _ = args.next();
    while (args.next()) |argument| {
        if (std.mem.eql(u8, argument, "--driver")) {
            options.video_driver = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, argument, "--exit-after")) {
            const raw = args.next() orelse return error.MissingValue;
            options.exit_after = std.fmt.parseFloat(f64, raw) catch return error.BadValue;
        } else if (std.mem.eql(u8, argument, "--log")) {
            options.log_state = true;
        } else if (std.mem.eql(u8, argument, "--simulate")) {
            const raw = args.next() orelse return error.MissingValue;
            options.simulate = std.fmt.parseInt(usize, raw, 10) catch return error.BadValue;
            if (options.simulate < 1 or options.simulate > world.max_fingers) return error.BadValue;
        } else if (std.mem.eql(u8, argument, "--help") or std.mem.eql(u8, argument, "-h")) {
            try usage(out);
            try out.flush();
            return;
        } else {
            try out.print("unknown argument: {s}\n", .{argument});
            try usage(out);
            try out.flush();
            return error.BadUsage;
        }
    }

    if (options.video_driver) |driver| {
        sdl3.hints.set(.video_driver, driver) catch |err| {
            try out.print("could not set the video_driver hint: {s}\n", .{@errorName(err)});
        };
    }

    const init_flags = sdl3.InitFlags{ .video = true };
    sdl3.init(init_flags) catch |err| {
        const message = sdl3.errors.get() orelse @errorName(err);
        try out.print("video init failed: {s}\n", .{message});
        try out.print("hint: a window needs a desktop session; the scripted path is --driver evdev\n", .{});
        try out.flush();
        return;
    };
    defer sdl3.quit(init_flags);
    defer sdl3.shutdown();

    const window: ?sdl3.video.Window = sdl3.video.Window.init("SDL3 ECS touch cube", 1280, 720, .{
        .resizable = true,
        .high_pixel_density = true,
    }) catch |err| blk: {
        const message = sdl3.errors.get() orelse @errorName(err);
        try out.print("window creation failed: {s}\n", .{message});
        break :blk null;
    };
    defer if (window) |w| w.deinit();

    const renderer: ?sdl3.render.Renderer = if (window) |w|
        sdl3.render.Renderer.init(w, null) catch |err| inner: {
            const message = sdl3.errors.get() orelse @errorName(err);
            try out.print("renderer creation failed: {s}\n", .{message});
            break :inner null;
        }
    else
        null;
    defer if (renderer) |r| r.deinit();

    if (options.log_state and renderer == null) {
        try out.print("renderer: none, running headless\n", .{});
        try out.flush();
    }

    var sim = try world.World.init(init.gpa);
    defer sim.deinit();

    var counts = Counts{};
    const frequency: f64 = @floatFromInt(sdl3.timer.getPerformanceFrequency());
    const start = sdl3.timer.getPerformanceCounter();

    var frame: usize = 0;
    var quit = false;
    while (!quit) {
        var width: f32 = 1280;
        var height: f32 = 720;
        if (renderer) |r| {
            const size = r.getOutputSize() catch .{ 0, 0 };
            width = @floatFromInt(size.@"0");
            height = @floatFromInt(size.@"1");
            if (width == 0 or height == 0) {
                width = 1280;
                height = 720;
            }
        }
        if (sim.session.get(&sim.entities, world.Viewport)) |viewport| {
            viewport.width = width;
            viewport.height = height;
        }

        if (options.simulate > 0) sdl_adapt.pushSynthetic(options.simulate, frame);

        const scale = sdl_adapt.mouseScale(window, width, height);

        var changed = false;
        while (sdl3.events.poll()) |event| {
            switch (event) {
                .quit, .terminating, .window_close_requested => quit = true,
                .key_down => |key| {
                    counts.key += 1;
                    if (key.key) |code| {
                        if (code == .escape or code == .q) quit = true;
                    }
                },
                else => {
                    if (sdl_adapt.commandFromPointer(event, width, height, scale[0], scale[1])) |command| {
                        switch (event) {
                            .finger_down, .mouse_button_down => counts.finger_down += 1,
                            .finger_motion, .mouse_motion => counts.finger_motion += 1,
                            .finger_up, .mouse_button_up => counts.finger_up += 1,
                            .finger_canceled => counts.finger_canceled += 1,
                            else => {},
                        }
                        switch (command) {
                            .began, .ended => changed = true,
                            .moved => {},
                        }
                        input.apply(&sim, command);
                    } else {
                        counts.other += 1;
                    }
                },
            }
            if (quit) break;
        }

        sim.exec();
        gesture.step(&sim);
        sim.exec();

        if (renderer) |r| {
            try draw.draw(&sim, r);
            try r.present();
        }

        if (options.log_state and changed) {
            const session = sim.sessionState();
            const pose = sim.pose();
            try out.print("state fingers={d} peak={d} total={d} yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2}\n", .{
                sim.liveCount(), session.peak, session.total,
                pose.yaw, pose.pitch, pose.roll, pose.zoom,
            });
            try out.flush();
        }

        frame += 1;
        if (options.exit_after > 0) {
            const now = sdl3.timer.getPerformanceCounter();
            const elapsed: f64 = @as(f64, @floatFromInt(now - start)) / frequency;
            if (elapsed >= options.exit_after) break;
        }
        sdl3.timer.delayMilliseconds(16);
    }

    if (options.log_state) {
        const session = sim.sessionState();
        const pose = sim.pose();
        try out.print("summary down={d} motion={d} up={d} canceled={d} keys={d} other={d} peak={d} total={d} yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2} frames={d} simulated={d}\n", .{
            counts.finger_down, counts.finger_motion, counts.finger_up,
            counts.finger_canceled, counts.key, counts.other,
            session.peak, session.total,
            pose.yaw, pose.pitch, pose.roll, pose.zoom,
            frame, options.simulate,
        });
        try out.flush();
    }
}

fn usage(out: Writer) !void {
    try out.print(
        \\usage: sdl3-ecs [options]
        \\
        \\  --driver NAME     force a video driver (wayland, x11, offscreen, dummy, evdev)
        \\  --exit-after SEC  close after this many seconds
        \\  --simulate COUNT  push COUNT synthetic contacts in a spinning pattern
        \\  --log             print a state line when a finger begins or ends, plus a summary
        \\  -h, --help        show this help
        \\
        \\one finger, or the left mouse button, drags the cube. the two lowest finger ids twist and zoom it.
        \\
    , .{});
}

test {
    _ = @import("geom.zig");
    _ = @import("world.zig");
    _ = @import("input.zig");
    _ = @import("gesture.zig");
    _ = @import("sdl_adapt.zig");
    _ = @import("draw.zig");
}

// `zig test` compiles with the default `std.options`, so the effect of the gate
// cannot be asserted here. The end-to-end check is scripts/smoke.sh.
test "the app gates the ecs log scope at info" {
    var gate: ?std.log.Level = null;
    inline for (std_options.log_scope_levels) |entry| {
        if (std.mem.eql(u8, @tagName(entry.scope), "ecs")) gate = entry.level;
    }
    try std.testing.expectEqual(std.log.Level.info, gate orelse std.log.Level.debug);
}
