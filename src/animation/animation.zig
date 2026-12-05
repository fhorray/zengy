//! Agnostic ECS Animation Domain (`official.animation`, `engine.animation/1`).
//!
//! Provides `TargetId`-addressed `AnimationClip`s, `AnimationPlayer` / `AnimationTarget`
//! ECS components, multi-clip weighted blending, and `.frame` / `.fixed` playback clocks.

pub const clip = @import("clip.zig");
pub const player = @import("player.zig");
pub const systems = @import("systems.zig");
pub const mod = @import("module.zig");

pub const MODULE_OWNER_ID = mod.MODULE_OWNER_ID;
pub const module = mod.module;

pub const TargetId = clip.TargetId;
pub const targetIdFromPath = clip.targetIdFromPath;
pub const targetIdFromName = clip.targetIdFromName;
pub const Interpolation = clip.Interpolation;
pub const TrackPath = clip.TrackPath;
pub const Curve = clip.Curve;
pub const Track = clip.Track;
pub const ClipEvent = clip.ClipEvent;
pub const TargetSample = clip.TargetSample;
pub const AnimationClip = clip.AnimationClip;

pub const PlaybackMode = player.PlaybackMode;
pub const AnimationClock = player.AnimationClock;
pub const ActiveAnimation = player.ActiveAnimation;
pub const AnimationPlayer = player.AnimationPlayer;
pub const AnimationTarget = player.AnimationTarget;
pub const AnimationTransitions = player.AnimationTransitions;
pub const AnimationMask = player.AnimationMask;
pub const AnimationGraphNode = player.AnimationGraphNode;
pub const AnimationGraph = player.AnimationGraph;

pub const AnimationService = systems.AnimationService;
pub const AnimationEventPayload = systems.AnimationEventPayload;
pub const evaluateGraphNode = systems.evaluateGraphNode;
pub const SetAdvance = systems.SetAdvance;
pub const SetApply = systems.SetApply;
