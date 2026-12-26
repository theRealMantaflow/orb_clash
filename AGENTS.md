# Orbit Clash — Workspace Rules & Game Design Spec

## Tech Stack & Constraints
- Framework: Flutter + Flame (Dart, null-safe). Target platform: Android (landscape orientation).
- Visuals: 100% procedural Canvas rendering (circles, rings, hex grid, glows, particle bursts). Do NOT require external PNG sprites, SVG files, or 3D models.
- Performance: Keep update loops allocation-light and target 60 FPS on mid-range Android devices.
- Quota Hygiene: Make clean, modular edits under `lib/src/`. Do NOT run `flutter build` or `flutter run` automatically unless explicitly asked; running `dart analyze` once after edits is fine.

## Game Objectives & Match Rules
- **Primary Goal:** Outlast 15 AI bots in a 90-second shrinking-zone arena—win by being the **last survivor standing** OR holding **Rank #1 on the live leaderboard** when the 90-second timer reaches 0.
- **Spawn Immunity:** All entities start each match with 1.5 seconds of spawn immunity (cannot be knocked out, lose orbs in clashes/steals, or take danger-zone drain, while still free to move and collect loose orbs).
- **Growth & Survival Loop:** Collect loose floor orbs matching your current polarity to build a protective spinning ring (up to 24 orbs), steal matching orbs from rivals, and stay inside the shrinking safe zone (stepping outside drains 1 orb per second and eliminates entities at 0 orbs).
- **Combat Objective:** Eliminate rival bots by hitting their center core with an **opposite-polarity** orbiting orb or Ring Shotgun projectile. Knockouts drop a burst of mixed Cyan/Magenta orbs and boost leaderboard score.
- **Boss Crown Objective:** Defeating a slower, high-orb **Boss Giant** drops a massive loot shower (14 orbs) and transfers the **Crown buff (+15% movement speed)** to the killer, making them the top target for remaining hunters.
- **Loss Condition:** Your run ends immediately if an opposite-polarity enemy orb/projectile hits your core, or if the danger zone ticks while your ring is at 0 orbs.
- **Meta Objective (Milestones 4+):** Earn coins from final placement and knockouts to permanently upgrade Starting Orbs, Ring Spin Speed, and Magnet Pickup Radius, and unlock procedural core skins.

## Core Mechanic: Polarity Flip + Ring Shotgun
- Player Core: A circular entity that can move freely in the arena and has an orbiting ring of small orbs.
- Two Polarities:
  - `Polarity.cyan` (`#00F0FF`)
  - `Polarity.magenta` (`#FF00AA`)
- Controls (Landscape Two-Thumb):
  - Left 65% of screen: Floating virtual joystick to steer the player core smoothly with light inertia.
  - Bottom-right Button 1 (Tap): **FLIP** — instantly switches player core and orbiting ring between Cyan and Magenta (0.6s cooldown).
  - Bottom-right Button 2 (Hold & Release): **SHOTGUN** — holding expands orbital ring radius 2.0x and reduces movement speed by 35%; releasing fires ALL orbiting orbs radially outward as fast projectiles (leaving the ring empty).
- Collision Matrix (Applies to Player and Bots):
  - **Loose Floor Orb pickup:** Entities automatically magnetize and collect loose orbs matching their CURRENT polarity. Opposite-polarity loose orbs are ignored/gently nudged.
  - **Ring Orb vs. Enemy Ring Orb (Opposite Polarity):** Both orbs shatter on impact with spark particles.
  - **Ring Orb vs. Enemy Ring Orb (Same Polarity):** Steal mechanic — the faster/attacking ring steals 1 matching orb from the rival ring (apply a 0.35s per-entity steal cooldown so orbs don't rapidly ping-pong).
  - **Orb or Shotgun Projectile vs. Enemy Core (Opposite Polarity):** INSTANT KNOCKOUT! Eliminated entity explodes into loose orbs (mixed Cyan & Magenta) + coin reward.
  - **Orb or Shotgun Projectile vs. Enemy Core (Same Polarity):** Harmless bounce/knockback with a ripple effect (forces players to flip to the opposite color before finishing a target).

## Flame Architecture & State Invariants (Do Not Break)
- **No Per-Frame Blurs:** NEVER use `MaskFilter.blur`, `BackdropFilter`, or `saveLayer` inside per-frame `render()` loops or HUD widgets. Use layered translucent shapes or pre-baked `ui.Image` / `ui.Picture` caches for neon glows and backgrounds.
- **Allocation-Free Hot Paths:** Pre-allocate and reuse `Paint`, `Path`, `TextPainter`, and scratch `Vector2` objects outside `update()` and `render()`. Use `distanceToSquared()` and broad-phase checks before nested collision loops.
- **Throttled HUD Sync:** Never push leaderboard or timer updates to Flutter overlays every frame; throttle HUD `ValueNotifier` updates to at most 5 Hz (every 0.2s) or only on state change.
- **Single World Space:** ALL gameplay components (`ArenaBackground`, `OrbEntity`, `LooseOrb`, `ShotgunProjectile`, `DangerZone`, particles) MUST be added to `world` (`world.add(...)`), NEVER directly to the root `FlameGame`.
- **Camera Tracking:** Set `camera.viewfinder.anchor = Anchor.center` and call `camera.follow(player)` whenever a match starts or restarts.
- **Single Coordinate Origin:** Use one consistent arena coordinate system everywhere (e.g., centered at `(0, 0)` from `-1200` to `+1200`, or `(0, 0)` to `(2400, 2400)` with center `(1200, 1200)`) across movement clamping, orb spawning, bot steering, and `DangerZone`.
- **Single Source of Truth for Orbs:** `orbitingOrbs.length` must be the ONLY source of truth for an entity's orb count—never maintain a separate counter that can desync after shotgun firing, clashes, steals, or danger-zone drain.
- **Safe Mutation:** Never add/remove entities from a list while iterating over that same list during `update()` collision checks; collect removals first or iterate over a snapshot copy.

## App Flow, Menus & Persistence (Milestone 4+)
- **Game States (`GameState`):** `menu`, `playing`, `paused`, `results`. App launches into `GameState.menu` over a live animated arena background (no active combat or `player` required until Play is tapped).
- **Landscape-First UI:** Every menu, shop, settings, and help overlay MUST fit comfortably on compact landscape phones (e.g., 720×360dp) without vertical overflow; use horizontal layouts, compact modals, and scrollable panels where needed.
- **No Blur in UI:** Never use `BackdropFilter` or heavy blur `BoxShadow` on menus/dialogs; use crisp dark translucent panels (`#0B0E1A` at ~90% opacity) with neon borders.
- **Persistent Progression (`StorageService`):** Save coins, all-time high score, best rank, matches played, 3 upgrades (Starting Orbs, Ring Spin Speed, Magnet Pickup Radius — 5 levels each), 6 procedural core skins, and user settings (Player Name, SFX, Screen Shake, Haptics, Left-Handed Controls).

## Folder Architecture
- `lib/main.dart` — App entry, landscape lock, `GameWidget` with Flutter HUD/menu overlays.
- `lib/src/config.dart` — Constants, arena size (2400x2400), colors, speeds, tuning knobs.
- `lib/src/orbit_clash_game.dart` — Main `FlameGame` class managing world, camera, match state, and overlays.
- `lib/src/components/` — `arena_background.dart`, `orb_entity.dart`, `orbiting_orb.dart`, `shotgun_projectile.dart`, `loose_orb.dart`, `bot_controller.dart`, `danger_zone.dart`, `particle_effects.dart`.
- `lib/src/services/` — `storage_service.dart`, `audio_service.dart`, `ad_service.dart`, `iap_service.dart`.
- `lib/src/ui/` — Flutter overlay widgets (HUD, joystick/buttons, Main Menu, Shop, Match Results).