//! Physics collision, sensor, and sleep lifecycle event types.

const engine = @import("engine");

/// Contact lifecycle phase emitted by collision callbacks.
pub const CollisionPhase = enum(u8) {
    started = 0,
    ended = 1,
};

/// Generic contact event between two physics entities.
pub const CollisionEvent = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    phase: CollisionPhase,
    normal: [3]f32 = .{ 0, 0, 0 },
    impulse: f32 = 0,
    is_sensor: bool = false,
};

/// Emitted when two solid colliders begin touching.
pub const CollisionStarted = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
    normal: [3]f32 = .{ 0, 0, 0 },
    impulse: f32 = 0,
};

/// Emitted when two solid colliders separate.
pub const CollisionEnded = struct {
    entity_a: engine.EntityHandle,
    entity_b: engine.EntityHandle,
};

/// Emitted when an entity enters a `Sensor` volume.
pub const SensorEntered = struct {
    sensor: engine.EntityHandle,
    other: engine.EntityHandle,
};

/// Emitted when an entity exits a `Sensor` volume.
pub const SensorExited = struct {
    sensor: engine.EntityHandle,
    other: engine.EntityHandle,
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
