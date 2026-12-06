//! Components and the session, cube, and centroid entities. The only sim store.

const std = @import("std");
const mr_ecs = @import("mr_ecs");

pub const max_fingers: usize = 16;
pub const sensitivity: f32 = 0.010;

pub const Finger = struct { id: u64 };
pub const Point = struct { x: f32, y: f32 };
pub const Previous = struct { x: f32, y: f32 };
pub const ColorIndex = struct { index: u8 };
pub const Cube = struct {};

/// The pinch pair chosen this frame: the two lowest finger ids and their points.
pub const Pair = struct {
    first_id: u64,
    second_id: u64,
    first_x: f32,
    first_y: f32,
    second_x: f32,
    second_y: f32,
};

pub const Pose = struct {
    yaw: f32 = 0.35,
    pitch: f32 = -0.30,
    roll: f32 = 0,
    zoom: f32 = 1,

    pub fn rotate(self: *Pose, delta_x: f32, delta_y: f32, gain: f32) void {
        self.yaw += delta_x * gain;
        self.pitch += delta_y * gain;
    }

    pub fn twist(self: *Pose, delta_angle: f32) void {
        self.roll += delta_angle;
    }

    pub fn scale(self: *Pose, factor: f32) void {
        if (!std.math.isFinite(factor) or factor <= 0) return;
        self.zoom = std.math.clamp(self.zoom * factor, 0.25, 4.0);
    }
};

pub const Viewport = struct { width: f32, height: f32 };
pub const Session = struct { peak: usize = 0, total: usize = 0 };
pub const GestureMemory = struct { distance: f32 = 0, angle: f32 = 0, valid: bool = false };
pub const Shown = struct {};

const QueuedFinger = struct {
    id: u64,
    entity: mr_ecs.Entity,
};

pub const World = struct {
    gpa: std.mem.Allocator,
    entities: mr_ecs.Entities,
    commands: mr_ecs.CmdBuf,
    session: mr_ecs.Entity,
    cube: mr_ecs.Entity,
    centroid: mr_ecs.Entity,
    /// Begins reserved in this command buffer. Invisible to iterators until `exec`.
    queued: [max_fingers]QueuedFinger = undefined,
    queued_len: u8 = 0,
    /// Visible fingers queued for destruction in this command buffer.
    ended_ids: [max_fingers]u64 = undefined,
    ended_len: u8 = 0,
    queued_ends: u8 = 0,

    pub fn init(gpa: std.mem.Allocator) !World {
        var entities = try mr_ecs.Entities.init(.{ .gpa = gpa });
        errdefer entities.deinit(gpa);

        var commands = try mr_ecs.CmdBuf.init(.{
            .name = "world",
            .gpa = gpa,
            .es = &entities,
        });
        errdefer commands.deinit(gpa, &entities);

        const session = mr_ecs.Entity.reserve(&commands);
        _ = session.add(&commands, Viewport, .{ .width = 1280, .height = 720 });
        _ = session.add(&commands, Session, .{});
        _ = session.add(&commands, GestureMemory, .{});

        const cube = mr_ecs.Entity.reserve(&commands);
        _ = cube.add(&commands, Cube, .{});
        _ = cube.add(&commands, Pose, .{});

        const centroid = mr_ecs.Entity.reserve(&commands);
        centroid.commit(&commands);

        mr_ecs.CmdBuf.Exec.immediate(&entities, &commands);

        return .{
            .gpa = gpa,
            .entities = entities,
            .commands = commands,
            .session = session,
            .cube = cube,
            .centroid = centroid,
        };
    }

    pub fn deinit(self: *World) void {
        self.commands.deinit(self.gpa, &self.entities);
        self.entities.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn exec(self: *World) void {
        mr_ecs.CmdBuf.Exec.immediate(&self.entities, &self.commands);
        self.queued_len = 0;
        self.ended_len = 0;
        self.queued_ends = 0;
    }

    pub fn sessionState(self: *const World) *Session {
        return self.session.get(&self.entities, Session).?;
    }

    pub fn pose(self: *const World) *Pose {
        return self.cube.get(&self.entities, Pose).?;
    }

    pub fn gestureMemory(self: *const World) *GestureMemory {
        return self.session.get(&self.entities, GestureMemory).?;
    }

    /// Fingers that exist or are reserved, minus ends queued in this buffer.
    pub fn liveCount(self: *const World) usize {
        var visible: usize = 0;
        var iter = self.entities.iterator(struct { finger: *Finger });
        while (iter.next(&self.entities)) |_| visible += 1;
        return visible + self.queued_len - self.queued_ends;
    }
};

test "world init leaves the cube at the default pose" {
    var world = try World.init(std.testing.allocator);
    defer world.deinit();

    const pose = world.pose();
    try std.testing.expectEqual(@as(f32, 0.35), pose.yaw);
    try std.testing.expectEqual(@as(f32, -0.30), pose.pitch);
    try std.testing.expectEqual(@as(f32, 0), pose.roll);
    try std.testing.expectEqual(@as(f32, 1), pose.zoom);
    try std.testing.expect(!world.centroid.has(&world.entities, Shown));
    try std.testing.expect(world.centroid.get(&world.entities, Point) == null);
    try std.testing.expect(world.centroid.get(&world.entities, Pair) == null);
}

test "pose scale clamps and ignores a non-finite factor" {
    var pose = Pose{};
    for (0..20) |_| pose.scale(3);
    try std.testing.expectEqual(@as(f32, 4.0), pose.zoom);
    for (0..20) |_| pose.scale(0.1);
    try std.testing.expectEqual(@as(f32, 0.25), pose.zoom);
    pose.scale(std.math.nan(f32));
    try std.testing.expectEqual(@as(f32, 0.25), pose.zoom);
}
