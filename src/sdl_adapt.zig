//! SDL finger and mouse events in, world commands out. The only module that does both.

const std = @import("std");
const sdl3 = @import("sdl3");
const input = @import("input.zig");

/// One stable id for the left mouse button. It is not an SDL finger id.
pub const mouse_finger_id: u64 = 0x6d6f_7573_6500_0001;

pub fn commandFromPointer(event: sdl3.events.Event, width: f32, height: f32, scale_x: f32, scale_y: f32) ?input.Command {
    if (commandFromFinger(event, width, height)) |command| return command;
    return commandFromMouse(event, scale_x, scale_y);
}

/// `scale_x` and `scale_y` turn window coordinates into renderer pixels.
pub fn mouseScale(window: ?sdl3.video.Window, width: f32, height: f32) struct { f32, f32 } {
    const current = window orelse return .{ 1, 1 };
    const size = current.getSize() catch return .{ 1, 1 };
    const window_w: f32 = @floatFromInt(size.@"0");
    const window_h: f32 = @floatFromInt(size.@"1");
    if (window_w == 0 or window_h == 0) return .{ 1, 1 };
    return .{ width / window_w, height / window_h };
}

fn commandFromFinger(event: sdl3.events.Event, width: f32, height: f32) ?input.Command {
    switch (event) {
        .finger_down => |finger| return .{ .began = .{
            .id = finger.finger_id.value,
            .x = finger.x * width,
            .y = finger.y * height,
        } },
        .finger_motion => |finger| return .{ .moved = .{
            .id = finger.finger_id.value,
            .x = finger.x * width,
            .y = finger.y * height,
        } },
        .finger_up, .finger_canceled => |finger| return .{ .ended = .{ .id = finger.finger_id.value } },
        else => return null,
    }
}

fn commandFromMouse(event: sdl3.events.Event, scale_x: f32, scale_y: f32) ?input.Command {
    switch (event) {
        .mouse_button_down => |mouse| {
            if (!isRealMouse(mouse.id) or mouse.button != .left) return null;
            return .{ .began = .{
                .id = mouse_finger_id,
                .x = mouse.x * scale_x,
                .y = mouse.y * scale_y,
            } };
        },
        .mouse_button_up => |mouse| {
            if (!isRealMouse(mouse.id) or mouse.button != .left) return null;
            return .{ .ended = .{ .id = mouse_finger_id } };
        },
        .mouse_motion => |mouse| {
            if (!isRealMouse(mouse.id) or !mouse.state.left) return null;
            return .{ .moved = .{
                .id = mouse_finger_id,
                .x = mouse.x * scale_x,
                .y = mouse.y * scale_y,
            } };
        },
        else => return null,
    }
}

/// Touch and pen input already arrive as finger events. SDL also copies them into mouse events.
fn isRealMouse(id: ?sdl3.mouse.Id) bool {
    const value = id orelse return true;
    return value.value != sdl3.mouse.Id.touch.value and value.value != sdl3.mouse.Id.pen.value;
}

pub fn pushSynthetic(count: usize, frame: usize) void {
    const device_id = sdl3.touch.Id{ .value = 0x7379_6e74_6865 };
    const turn: f32 = 2 * std.math.pi * @as(f32, @floatFromInt(frame)) / 240.0;
    const spread: f32 = 0.20 + 0.08 * @sin(turn * 3);

    for (0..count) |index| {
        const from: f32 = @floatFromInt(index);
        const total: f32 = @floatFromInt(count);
        const angle = turn + (2 * std.math.pi * from / total);
        const finger = sdl3.events.TouchFinger{
            .common = .{ .timestamp = 0 },
            .id = device_id,
            .finger_id = .{ .value = 900 + @as(u64, @intCast(index)) },
            .x = 0.5 + spread * @cos(angle),
            .y = 0.5 + spread * @sin(angle),
            .dx = 0,
            .dy = 0,
            .pressure = 1,
            .window_id = null,
        };
        const event: sdl3.events.Event = if (frame == 0)
            .{ .finger_down = finger }
        else
            .{ .finger_motion = finger };
        sdl3.events.push(event) catch {};
    }
}

test "a down event at the center becomes a began command in pixels" {
    const event: sdl3.events.Event = .{ .finger_down = .{
        .common = .{ .timestamp = 0 },
        .id = .{ .value = 1 },
        .finger_id = .{ .value = 7 },
        .x = 0.5,
        .y = 0.5,
        .dx = 0,
        .dy = 0,
        .pressure = 1,
        .window_id = null,
    } };
    const command = commandFromPointer(event, 1280, 720, 1, 1) orelse return error.MissingCommand;
    switch (command) {
        .began => |began| {
            try std.testing.expectEqual(@as(u64, 7), began.id);
            try std.testing.expectEqual(@as(f32, 640), began.x);
            try std.testing.expectEqual(@as(f32, 360), began.y);
        },
        else => return error.WrongCommand,
    }
}

fn leftButton(down: bool, x: f32, y: f32, id: ?sdl3.mouse.Id) sdl3.events.Event {
    return .{ .mouse_button_down = .{
        .common = .{ .timestamp = 0 },
        .id = id,
        .button = .left,
        .down = down,
        .clicks = 1,
        .x = x,
        .y = y,
    } };
}

test "a left click is one finger in renderer pixels" {
    const command = commandFromPointer(leftButton(true, 100, 40, null), 1280, 720, 2, 2) orelse return error.MissingCommand;
    switch (command) {
        .began => |began| {
            try std.testing.expectEqual(mouse_finger_id, began.id);
            try std.testing.expectEqual(@as(f32, 200), began.x);
            try std.testing.expectEqual(@as(f32, 80), began.y);
        },
        else => return error.WrongCommand,
    }
}

test "a touch-synthesized mouse event is not a second finger" {
    try std.testing.expect(commandFromPointer(leftButton(true, 10, 10, sdl3.mouse.Id.touch), 100, 100, 1, 1) == null);
}

test "mouse motion counts only while the left button is held" {
    const idle: sdl3.events.Event = .{ .mouse_motion = .{
        .common = .{ .timestamp = 0 },
        .state = .{ .left = false, .middle = false, .right = false, .side1 = false, .side2 = false },
        .x = 12,
        .y = 12,
        .x_rel = 1,
        .y_rel = 1,
    } };
    try std.testing.expect(commandFromPointer(idle, 100, 100, 1, 1) == null);

    var held = idle;
    held.mouse_motion.state.left = true;
    const command = commandFromPointer(held, 100, 100, 1, 1) orelse return error.MissingCommand;
    switch (command) {
        .moved => |moved| try std.testing.expectEqual(mouse_finger_id, moved.id),
        else => return error.WrongCommand,
    }
}
