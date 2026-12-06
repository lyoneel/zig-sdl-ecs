//! Frame-local finger commands. Commands queue into the world and do not execute themselves.

const std = @import("std");
const mr_ecs = @import("mr_ecs");
const world = @import("world.zig");

pub const Command = union(enum) {
    began: struct { id: u64, x: f32, y: f32 },
    moved: struct { id: u64, x: f32, y: f32 },
    ended: struct { id: u64 },
};

pub fn apply(sim: *world.World, command: Command) void {
    switch (command) {
        .began => |began| begin(sim, began.id, began.x, began.y),
        .moved => |moved| move(sim, moved.id, moved.x, moved.y),
        .ended => |ended| end(sim, ended.id),
    }
}

fn begin(sim: *world.World, id: u64, x: f32, y: f32) void {
    if (find(sim, id)) |entity| {
        writePoint(sim, entity, x, y);
        return;
    }
    if (sim.liveCount() >= world.max_fingers) return;

    const entity = mr_ecs.Entity.reserve(&sim.commands);
    const session = sim.sessionState();
    const color: u8 = @intCast(session.total % 6);
    _ = entity.add(&sim.commands, world.Finger, .{ .id = id });
    _ = entity.add(&sim.commands, world.Point, .{ .x = x, .y = y });
    _ = entity.add(&sim.commands, world.Previous, .{ .x = x, .y = y });
    _ = entity.add(&sim.commands, world.ColorIndex, .{ .index = color });
    session.total += 1;

    sim.queued[sim.queued_len] = .{ .id = id, .entity = entity };
    sim.queued_len += 1;
    const live = sim.liveCount();
    if (live > session.peak) session.peak = live;
}

fn move(sim: *world.World, id: u64, x: f32, y: f32) void {
    const entity = find(sim, id) orelse return;
    writePoint(sim, entity, x, y);
}

fn end(sim: *world.World, id: u64) void {
    if (queuedIndex(sim, id)) |index| {
        const entity = sim.queued[index].entity;
        sim.queued[index] = sim.queued[sim.queued_len - 1];
        sim.queued_len -= 1;
        entity.destroy(&sim.commands);
        return;
    }
    if (endedAlready(sim, id)) return;
    const entity = findVisible(sim, id) orelse return;
    sim.ended_ids[sim.ended_len] = id;
    sim.ended_len += 1;
    sim.queued_ends += 1;
    entity.destroy(&sim.commands);
}

fn writePoint(sim: *world.World, entity: mr_ecs.Entity, x: f32, y: f32) void {
    if (entity.get(&sim.entities, world.Point)) |point| {
        point.x = x;
        point.y = y;
        return;
    }
    _ = entity.add(&sim.commands, world.Point, .{ .x = x, .y = y });
}

/// The finger that will exist after `exec`. A queued rebirth wins over a visible
/// entity already queued for destruction. That visible entity is skipped.
fn find(sim: *world.World, id: u64) ?mr_ecs.Entity {
    if (queuedIndex(sim, id)) |index| return sim.queued[index].entity;
    if (endedAlready(sim, id)) return null;
    return findVisible(sim, id);
}

fn findVisible(sim: *world.World, id: u64) ?mr_ecs.Entity {
    var iter = sim.entities.iterator(struct {
        entity: mr_ecs.Entity,
        finger: *world.Finger,
    });
    while (iter.next(&sim.entities)) |view| {
        if (view.finger.id == id) return view.entity;
    }
    return null;
}

fn queuedIndex(sim: *world.World, id: u64) ?usize {
    for (sim.queued[0..sim.queued_len], 0..) |slot, index| {
        if (slot.id == id) return index;
    }
    return null;
}

fn endedAlready(sim: *const world.World, id: u64) bool {
    for (sim.ended_ids[0..sim.ended_len]) |existing| {
        if (existing == id) return true;
    }
    return false;
}

fn fingerEntities(sim: *world.World) usize {
    var count: usize = 0;
    var iter = sim.entities.iterator(struct { finger: *world.Finger });
    while (iter.next(&sim.entities)) |_| count += 1;
    return count;
}

test "a repeated begin does not count a second finger" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    apply(&sim, .{ .began = .{ .id = 1, .x = 10, .y = 20 } });
    apply(&sim, .{ .began = .{ .id = 1, .x = 30, .y = 40 } });
    sim.exec();

    try std.testing.expectEqual(@as(usize, 1), fingerEntities(&sim));
    try std.testing.expectEqual(@as(usize, 1), sim.sessionState().total);
    const point = findVisible(&sim, 1).?.get(&sim.entities, world.Point).?;
    try std.testing.expectEqual(@as(f32, 30), point.x);
    try std.testing.expectEqual(@as(f32, 40), point.y);
}

test "ending the middle finger twice leaves the peak" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    apply(&sim, .{ .began = .{ .id = 1, .x = 0, .y = 0 } });
    apply(&sim, .{ .began = .{ .id = 2, .x = 0, .y = 0 } });
    apply(&sim, .{ .began = .{ .id = 3, .x = 0, .y = 0 } });
    apply(&sim, .{ .ended = .{ .id = 2 } });
    apply(&sim, .{ .ended = .{ .id = 2 } });
    apply(&sim, .{ .ended = .{ .id = 1 } });
    sim.exec();

    try std.testing.expectEqual(@as(usize, 1), fingerEntities(&sim));
    try std.testing.expectEqual(@as(usize, 3), sim.sessionState().peak);
    try std.testing.expectEqual(@as(usize, 3), sim.sessionState().total);
    try std.testing.expect(findVisible(&sim, 3) != null);
}

test "the seventeenth begin is ignored" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    for (0..world.max_fingers) |index| {
        apply(&sim, .{ .began = .{ .id = index + 1, .x = 0, .y = 0 } });
    }
    const total = sim.sessionState().total;
    apply(&sim, .{ .began = .{ .id = 99, .x = 1, .y = 1 } });
    sim.exec();

    try std.testing.expectEqual(total, sim.sessionState().total);
    try std.testing.expectEqual(world.max_fingers, sim.sessionState().total);
    try std.testing.expect(findVisible(&sim, 99) == null);
}

test "an ended finger can begin again before exec" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    apply(&sim, .{ .began = .{ .id = 1, .x = 10, .y = 10 } });
    sim.exec();

    apply(&sim, .{ .ended = .{ .id = 1 } });
    apply(&sim, .{ .began = .{ .id = 1, .x = 40, .y = 50 } });
    apply(&sim, .{ .moved = .{ .id = 1, .x = 70, .y = 80 } });
    sim.exec();

    try std.testing.expectEqual(@as(usize, 1), fingerEntities(&sim));
    try std.testing.expectEqual(@as(usize, 2), sim.sessionState().total);
    const point = findVisible(&sim, 1).?.get(&sim.entities, world.Point).?;
    try std.testing.expectEqual(@as(f32, 70), point.x);
    try std.testing.expectEqual(@as(f32, 80), point.y);
}

test "up then down then up in one frame leaves no finger" {
    var sim = try world.World.init(std.testing.allocator);
    defer sim.deinit();

    apply(&sim, .{ .began = .{ .id = 1, .x = 0, .y = 0 } });
    sim.exec();

    apply(&sim, .{ .ended = .{ .id = 1 } });
    apply(&sim, .{ .began = .{ .id = 1, .x = 5, .y = 5 } });
    apply(&sim, .{ .ended = .{ .id = 1 } });
    sim.exec();

    try std.testing.expectEqual(@as(usize, 0), fingerEntities(&sim));
    try std.testing.expectEqual(@as(usize, 2), sim.sessionState().total);
}
