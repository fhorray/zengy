//! Physics collision, sensor, and sleep lifecycle event types.

const engine = @import("engine");

/// Contact lifecycle phase emitted by collision callbacks.
pub const CollisionPhase = enum(u8) {
    started = 0,
    ended = 1,
};

/// Identifies both the owning body entity and the specific collider entity involved in a contact.
pub const ContactParticipant = struct {
    body_entity: engine.EntityHandle,
    collider_entity: engine.EntityHandle,
};

/// Generic contact event between two physics entities (including child collider identity).
pub const CollisionEvent = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    collider_entity_a: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    collider_entity_b: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    phase: CollisionPhase,
    normal: [3]f32 = .{ 0, 0, 0 },
    impulse: f32 = 0,
    is_sensor: bool = false,

    pub fn participantA(self: CollisionEvent) ContactParticipant {
        return .{
            .body_entity = self.entity_a,
            .collider_entity = if (self.collider_entity_a.index != 0) self.collider_entity_a else self.entity_a,
        };
    }

    pub fn participantB(self: CollisionEvent) ContactParticipant {
        return .{
            .body_entity = self.entity_b,
            .collider_entity = if (self.collider_entity_b.index != 0) self.collider_entity_b else self.entity_b,
        };
    }
};

/// Emitted when two solid colliders begin touching.
pub const CollisionStarted = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    collider_entity_a: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    collider_entity_b: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    normal: [3]f32 = .{ 0, 0, 0 },
    impulse: f32 = 0,
};

/// Emitted when two solid colliders separate.
pub const CollisionEnded = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    collider_entity_a: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    collider_entity_b: engine.EntityHandle = .{ .index = 0, .generation = 0 },
};

/// Emitted when an entity enters a `Sensor` volume.
pub const SensorEntered = struct {
    sensor: engine.EntityHandle,
    other: engine.EntityHandle,
    sensor_collider: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    other_collider: engine.EntityHandle = .{ .index = 0, .generation = 0 },
};

/// Emitted when an entity exits a `Sensor` volume.
pub const SensorExited = struct {
    sensor: engine.EntityHandle,
    other: engine.EntityHandle,
    sensor_collider: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    other_collider: engine.EntityHandle = .{ .index = 0, .generation = 0 },
};

/// Emitted when contact impulse exceeds a threshold.
pub const ContactForceEvent = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    total_impulse: f32,
    normal: [3]f32,
};

/// Emitted when a body transitions to sleep.
pub const BodySleeping = struct {
    entity: engine.EntityHandle,
};

/// Emitted when a sleeping body wakes up.
pub const BodyWokeUp = struct {
    entity: engine.EntityHandle,
};
