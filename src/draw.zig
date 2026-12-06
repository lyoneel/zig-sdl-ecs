//! Read the world and draw it. This module does not write sim state.

const std = @import("std");
const sdl3 = @import("sdl3");
const geom = @import("geom.zig");
const world = @import("world.zig");

const pixels = sdl3.pixels;

pub fn draw(sim: *const world.World, renderer: sdl3.render.Renderer) !void {
    const viewport = sim.session.get(&sim.entities, world.Viewport).?;
    try renderer.setDrawColor(.{ .r = 18, .g = 18, .b = 26, .a = 255 });
    try renderer.clear();

    var cubes = sim.entities.iterator(struct {
        cube: *world.Cube,
        pose: *world.Pose,
    });
    if (cubes.next(&sim.entities)) |view| {
        try drawCube(renderer, view.pose.*, viewport.width, viewport.height);
    }

    var fingers = sim.entities.iterator(struct {
        point: *world.Point,
        color: *world.ColorIndex,
    });
    while (fingers.next(&sim.entities)) |view| {
        try drawMarker(renderer, view.point.x, view.point.y, geom.ring_radius, palette(view.color.index));
    }
    if (sim.centroid.get(&sim.entities, world.Pair)) |pair| {
        try renderer.setDrawColor(.{ .r = 120, .g = 140, .b = 170, .a = 255 });
        try renderer.renderLine(
            .{ .x = pair.first_x, .y = pair.first_y },
            .{ .x = pair.second_x, .y = pair.second_y },
        );
    }

    if (sim.centroid.has(&sim.entities, world.Shown)) {
        if (sim.centroid.get(&sim.entities, world.Point)) |point| {
            try drawMarker(renderer, point.x, point.y, 24, .{ .r = 255, .g = 255, .b = 255, .a = 255 });
        }
    }

    const session = sim.sessionState();
    const pose = sim.pose();
    try renderer.setDrawColor(.{ .r = 235, .g = 235, .b = 240, .a = 255 });
    try debugText(renderer, 16, 16, "fingers={d} peak={d} total={d}", .{
        sim.liveCount(), session.peak, session.total,
    });
    try debugText(renderer, 16, 34, "yaw={d:.2} pitch={d:.2} roll={d:.2} zoom={d:.2}", .{
        pose.yaw, pose.pitch, pose.roll, pose.zoom,
    });
    try renderer.renderDebugText(
        .{ .x = 16, .y = 52 },
        "1 finger or left mouse: rotate   2 fingers: twist + zoom   Esc: quit",
    );
}

fn drawCube(renderer: sdl3.render.Renderer, pose: world.Pose, width: f32, height: f32) !void {
    var projected: [geom.vertex_count]geom.Projected = undefined;
    for (0..geom.vertex_count) |index| {
        projected[index] = geom.project(index, pose.yaw, pose.pitch, pose.roll, pose.zoom, width, height);
    }

    for (geom.edges) |edge| {
        const a = projected[edge[0]];
        const b = projected[edge[1]];
        const shade = edgeShade(a.depth, b.depth);
        try renderer.setDrawColor(.{ .r = 120, .g = shade, .b = shade, .a = 255 });
        try renderer.renderLine(.{ .x = a.x, .y = a.y }, .{ .x = b.x, .y = b.y });
    }

    try renderer.setDrawColor(.{ .r = 255, .g = 235, .b = 160, .a = 255 });
    for (projected) |point| {
        try renderer.renderPoint(.{ .x = point.x, .y = point.y });
    }
}

fn drawMarker(renderer: sdl3.render.Renderer, x: f32, y: f32, radius: f32, color: pixels.Color) !void {
    try renderer.setDrawColor(color);
    try drawRing(renderer, x, y, radius);
    try drawRing(renderer, x, y, radius * 0.62);
    const arm = radius * 0.35;
    try renderer.renderLine(.{ .x = x - arm, .y = y }, .{ .x = x + arm, .y = y });
    try renderer.renderLine(.{ .x = x, .y = y - arm }, .{ .x = x, .y = y + arm });
}

fn drawRing(renderer: sdl3.render.Renderer, x: f32, y: f32, radius: f32) !void {
    const points = geom.ringPoints(x, y, radius);
    var sdl_points: [geom.ring_segments + 1]sdl3.rect.FPoint = undefined;
    for (&sdl_points, points) |*dst, src| dst.* = .{ .x = src.x, .y = src.y };
    try renderer.renderLines(&sdl_points);
}

/// One contact colour per spawn order, cycling over six entries.
pub fn palette(index: u8) pixels.Color {
    return switch (index % 6) {
        0 => .{ .r = 90, .g = 200, .b = 255, .a = 255 },
        1 => .{ .r = 255, .g = 170, .b = 80, .a = 255 },
        2 => .{ .r = 120, .g = 240, .b = 140, .a = 255 },
        3 => .{ .r = 240, .g = 120, .b = 200, .a = 255 },
        4 => .{ .r = 250, .g = 230, .b = 90, .a = 255 },
        else => .{ .r = 200, .g = 200, .b = 210, .a = 255 },
    };
}

fn debugText(renderer: sdl3.render.Renderer, x: f32, y: f32, comptime fmt: []const u8, args: anytype) !void {
    var buffer: [256:0]u8 = undefined;
    const text = try hudText(&buffer, fmt, args);
    try renderer.renderDebugText(.{ .x = x, .y = y }, text);
}

/// Debug text is one fixed buffer per line, so an overflowing line is an error
/// rather than a silent cut.
pub fn hudText(buffer: anytype, comptime fmt: []const u8, args: anytype) ![:0]const u8 {
    return std.mem.printSentinel(buffer, fmt, args, 0) catch return error.HudTextTooLong;
}

/// Edge midpoint depth mapped to a green-blue shade, clamped to the visible band.
pub fn edgeShade(near: f32, far: f32) u8 {
    const depth = (near + far) * 0.5;
    const value = 255.0 - (depth - geom.camera_distance + 1.0) * 70.0;
    return @intFromFloat(std.math.clamp(value, 70.0, 255.0));
}

test "the contact palette cycles and keeps six distinct colours" {
    const first = palette(0);
    const wrapped = palette(6);
    try std.testing.expectEqual(first.r, wrapped.r);
    try std.testing.expectEqual(first.g, wrapped.g);
    try std.testing.expectEqual(first.b, wrapped.b);

    var signatures: [6]u32 = undefined;
    for (0..6) |index| {
        const color = palette(@intCast(index));
        signatures[index] = (@as(u32, color.r) << 16) | (@as(u32, color.g) << 8) | @as(u32, color.b);
    }
    for (0..6) |a| {
        for (a + 1..6) |b| {
            try std.testing.expect(signatures[a] != signatures[b]);
        }
    }
}

test "edge shade darkens with depth and stays inside the band" {
    try std.testing.expectEqual(@as(u8, 255), edgeShade(geom.camera_distance - 1.0, geom.camera_distance - 1.0));
    try std.testing.expectEqual(@as(u8, 70), edgeShade(50, 50));
    const near = edgeShade(3.6, 3.6);
    const far = edgeShade(5.4, 5.4);
    try std.testing.expect(near > far);
}

test "hud text formats into the line buffer and reports an overflow" {
    var line: [32:0]u8 = undefined;
    const text = try hudText(&line, "fingers={d} peak={d}", .{ 3, 5 });
    try std.testing.expectEqualStrings("fingers=3 peak=5", text);

    var wide: [16:0]u8 = undefined;
    const padding = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx";
    try std.testing.expectError(error.HudTextTooLong, hudText(&wide, "{s}", .{padding}));
}
