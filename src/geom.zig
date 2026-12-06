//! Cube projection and contact-ring geometry. No SDL and no entity storage.

const std = @import("std");

pub const vertex_count = 8;
pub const edge_count = 12;
pub const camera_distance: f32 = 4.0;
pub const ring_segments = 40;
pub const ring_radius: f32 = 64;

pub const Projected = struct {
    x: f32,
    y: f32,
    depth: f32,
};

pub const RingPoint = struct {
    x: f32,
    y: f32,
};

const vertices = [vertex_count][3]f32{
    .{ -1, -1, -1 },
    .{ 1, -1, -1 },
    .{ 1, 1, -1 },
    .{ -1, 1, -1 },
    .{ -1, -1, 1 },
    .{ 1, -1, 1 },
    .{ 1, 1, 1 },
    .{ -1, 1, 1 },
};

pub const edges = [edge_count][2]usize{
    .{ 0, 1 }, .{ 1, 2 }, .{ 2, 3 }, .{ 3, 0 },
    .{ 4, 5 }, .{ 5, 6 }, .{ 6, 7 }, .{ 7, 4 },
    .{ 0, 4 }, .{ 1, 5 }, .{ 2, 6 }, .{ 3, 7 },
};

/// Vertex index after a +90 degree yaw about Y: (x, y, z) becomes (z, y, -x).
pub const yaw_quarter_source = [vertex_count]usize{ 4, 0, 3, 7, 5, 1, 2, 6 };

/// Roll about Z, then pitch about X, then yaw about Y, then perspective.
pub fn project(index: usize, yaw: f32, pitch: f32, roll: f32, zoom: f32, width: f32, height: f32) Projected {
    const source = vertices[index];
    const cx = @cos(yaw);
    const sx = @sin(yaw);
    const cy = @cos(pitch);
    const sy = @sin(pitch);
    const cz = @cos(roll);
    const sz = @sin(roll);

    var vx = source[0];
    var vy = source[1];
    var vz = source[2];

    const rx = cz * vx - sz * vy;
    const ry = sz * vx + cz * vy;
    vx = rx;
    vy = ry;

    const py = cy * vy - sy * vz;
    const pz = sy * vy + cy * vz;
    vy = py;
    vz = pz;

    const qx = cx * vx + sx * vz;
    const qz = -sx * vx + cx * vz;
    vx = qx;
    vz = qz;

    const depth = vz + camera_distance;
    const focal = @min(width, height) * 0.42 * zoom;
    const scale = focal / depth;
    return .{
        .x = width * 0.5 + vx * scale,
        .y = height * 0.5 + vy * scale,
        .depth = depth,
    };
}

pub fn ringPoints(x: f32, y: f32, radius: f32) [ring_segments + 1]RingPoint {
    var points: [ring_segments + 1]RingPoint = undefined;
    const turns: f32 = 2 * std.math.pi;
    for (0..ring_segments) |index| {
        const from: f32 = @floatFromInt(index);
        const total: f32 = @floatFromInt(ring_segments);
        const angle = turns * from / total;
        points[index] = .{ .x = x + radius * @cos(angle), .y = y + radius * @sin(angle) };
    }
    points[ring_segments] = points[0];
    return points;
}

test "default pose projections are finite and in front of the camera" {
    for (0..vertex_count) |index| {
        const point = project(index, 0.35, -0.30, 0, 1, 1280, 720);
        try std.testing.expect(std.math.isFinite(point.x));
        try std.testing.expect(std.math.isFinite(point.y));
        try std.testing.expect(point.depth > 0);
    }
}

test "quarter turn yaw maps each vertex onto the probe source" {
    for (0..vertex_count) |index| {
        const turned = project(index, std.math.pi / 2.0, 0, 0, 1, 1280, 720);
        const expected = project(yaw_quarter_source[index], 0, 0, 0, 1, 1280, 720);
        try std.testing.expectApproxEqAbs(expected.x, turned.x, 0.001);
        try std.testing.expectApproxEqAbs(expected.y, turned.y, 0.001);
        try std.testing.expectApproxEqAbs(expected.depth, turned.depth, 0.001);
    }
}

test "ring polygon is closed and the right radius" {
    const points = ringPoints(300, 200, 64);
    try std.testing.expectEqual(ring_segments + 1, points.len);
    try std.testing.expectEqual(points[0].x, points[ring_segments].x);
    try std.testing.expectEqual(points[0].y, points[ring_segments].y);
    for (points) |point| {
        const dx = point.x - 300;
        const dy = point.y - 200;
        try std.testing.expectApproxEqAbs(@as(f32, 64), @sqrt(dx * dx + dy * dy), 0.01);
    }
}
