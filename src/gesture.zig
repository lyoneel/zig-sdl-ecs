//! One gesture pass over the fingers that are already visible.

const std = @import("std");
const mr_ecs = @import("mr_ecs");
const input = @import("input.zig");
const world = @import("world.zig");

const Sample = struct {
    entity: mr_ecs.Entity,
    id: u64,
    x: f32,
    y: f32,
    prev_x: f32,
    prev_y: f32,
};

pub fn step(sim: *world.World) void {
    var samples: [world.max_fingers]Sample = undefined;
    var len: usize = 0;
    var iter = sim.entities.iterator(struct {
        entity: mr_ecs.Entity,
        finger: *world.Finger,
        point: *world.Point,
        previous: *world.Previous,
    });
    while (iter.next(&sim.entities)) |view| {
        if (len == samples.len) break;
        samples[len] = .{
            .entity = view.entity,
            .id = view.finger.id,
            .x = view.point.x,
            .y = view.point.y,
            .prev_x = view.previous.x,
            .prev_y = view.previous.y,
        };
        len += 1;
    }
    std.mem.sort(Sample, samples[0..len], {}, lessId);

    const pose = sim.pose();
    const memory = sim.gestureMemory();
    if (len == 1 and (samples[0].x != samples[0].prev_x or samples[0].y != samples[0].prev_y)) {
        pose.rotate(samples[0].x - samples[0].prev_x, samples[0].y - samples[0].prev_y, world.sensitivity);
    }
    if (len >= 2) {
        const dx = samples[1].x - samples[0].x;
        const dy = samples[1].y - samples[0].y;
        const distance = @sqrt(dx * dx + dy * dy);
        const angle = std.math.atan2(dy, dx);
        if (memory.valid) {
            pose.twist(angleDelta(memory.angle, angle));
            if (memory.distance > 0) pose.scale(distance / memory.distance);
        }
        memory.distance = distance;
        memory.angle = angle;
        memory.valid = true;
    }
    if (len < 2) memory.valid = false;

    for (samples[0..len]) |sample| {
        if (sample.entity.get(&sim.entities, world.Previous)) |previous| {
            previous.x = sample.x;
            previous.y = sample.y;
        }
    }

    const shown = sim.centroid.has(&sim.entities, world.Shown);
    if (len >= 2) {
        const mid_x = (samples[0].x + samples[1].x) * 0.5;
        const mid_y = (samples[0].y + samples[1].y) * 0.5;
        const pair_value = world.Pair{
            .first_id = samples[0].id,
            .second_id = samples[1].id,
            .first_x = samples[0].x,
            .first_y = samples[0].y,
            .second_x = samples[1].x,
            .second_y = samples[1].y,
        };
        if (!shown) {
            _ = sim.centroid.add(&sim.commands, world.Shown, .{});
            _ = sim.centroid.add(&sim.commands, world.Point, .{ .x = mid_x, .y = mid_y });
            _ = sim.centroid.add(&sim.commands, world.Pair, pair_value);
        } else {
            if (sim.centroid.get(&sim.entities, world.Point)) |point| {
                point.x = mid_x;
                point.y = mid_y;
            }
            if (sim.centroid.get(&sim.entities, world.Pair)) |pair| {
                pair.* = pair_value;
            }
        }
    } else if (shown) {
        sim.centroid.remove(&sim.commands, world.Shown);
        sim.centroid.remove(&sim.commands, world.Point);
        sim.centroid.remove(&sim.commands, world.Pair);
    }
}

fn lessId(_: void, a: Sample, b: Sample) bool {
    return a.id < b.id;
}

fn angleDelta(from: f32, to: f32) f32 {
    var delta = to - from;
    while (delta > std.math.pi) delta -= 2 * std.math.pi;
    while (delta < -std.math.pi) delta += 2 * std.math.pi;
    return delta;
}

fn pump(sim: *world.World, command: input.Command) void {
    input.apply(sim, command);
    sim.exec();
    step(sim);
    sim.exec();
}

test "one finger drag rotates the cube" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    pump(&sim, .{ .began = .{ .id = 1, .x = 640, .y = 360 } });
    pump(&sim, .{ .moved = .{ .id = 1, .x = 768, .y = 360 } });

    try std.testing.expectApproxEqAbs(@as(f32, 0.35 + 1.28), sim.pose().yaw, 0.001);
    try std.testing.expectEqual(@as(f32, 0), sim.pose().roll);

    pump(&sim, .{ .ended = .{ .id = 1 } });
    try std.testing.expectEqual(@as(usize, 0), sim.liveCount());
    try std.testing.expectEqual(@as(usize, 1), sim.sessionState().peak);
    try std.testing.expectEqual(@as(usize, 1), sim.sessionState().total);
}

test "two fingers twist and zoom and show the centroid" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    pump(&sim, .{ .began = .{ .id = 1, .x = 320, .y = 360 } });
    pump(&sim, .{ .began = .{ .id = 2, .x = 960, .y = 360 } });
    pump(&sim, .{ .moved = .{ .id = 2, .x = 960, .y = 648 } });

    try std.testing.expectApproxEqAbs(@as(f32, 0.42285), sim.pose().roll, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 1.09659), sim.pose().zoom, 0.001);
    try std.testing.expectEqual(@as(f32, 0.35), sim.pose().yaw);
    try std.testing.expect(sim.centroid.has(&sim.entities, world.Shown));
    const point = sim.centroid.get(&sim.entities, world.Point).?;
    try std.testing.expectApproxEqAbs(@as(f32, 640), point.x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 504), point.y, 0.001);
    const pair = sim.centroid.get(&sim.entities, world.Pair).?;
    try std.testing.expectEqual(@as(u64, 1), pair.first_id);
    try std.testing.expectEqual(@as(u64, 2), pair.second_id);
    try std.testing.expectApproxEqAbs(@as(f32, 320), pair.first_x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 960), pair.second_x, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 648), pair.second_y, 0.001);

    pump(&sim, .{ .ended = .{ .id = 2 } });
    try std.testing.expect(!sim.centroid.has(&sim.entities, world.Shown));
    try std.testing.expect(sim.centroid.get(&sim.entities, world.Point) == null);
    try std.testing.expect(sim.centroid.get(&sim.entities, world.Pair) == null);
}

test "a third finger does not move the pair" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    pump(&sim, .{ .began = .{ .id = 1, .x = 320, .y = 360 } });
    pump(&sim, .{ .began = .{ .id = 2, .x = 960, .y = 360 } });
    pump(&sim, .{ .began = .{ .id = 9, .x = 100, .y = 100 } });
    const before_x = sim.centroid.get(&sim.entities, world.Point).?.x;
    const before_y = sim.centroid.get(&sim.entities, world.Point).?.y;
    const yaw = sim.pose().yaw;
    const roll = sim.pose().roll;
    const zoom = sim.pose().zoom;

    pump(&sim, .{ .moved = .{ .id = 9, .x = 1100, .y = 40 } });

    const point = sim.centroid.get(&sim.entities, world.Point).?;
    try std.testing.expectApproxEqAbs(before_x, point.x, 0.001);
    try std.testing.expectApproxEqAbs(before_y, point.y, 0.001);
    const pair = sim.centroid.get(&sim.entities, world.Pair).?;
    try std.testing.expectEqual(@as(u64, 1), pair.first_id);
    try std.testing.expectEqual(@as(u64, 2), pair.second_id);
    try std.testing.expectEqual(yaw, sim.pose().yaw);
    try std.testing.expectEqual(roll, sim.pose().roll);
    try std.testing.expectEqual(zoom, sim.pose().zoom);
}
