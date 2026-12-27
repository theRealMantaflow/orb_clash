# Orbit Clash — Workspace Rules & Game Design Spec

## Tech Stack & Constraints
- Framework: Flutter + Flame (Dart, null-safe). Target platform: Android (landscape orientation).
- Visuals: 100% procedural Canvas rendering (circles, rings, hex grid, glows, particle bursts). Do NOT require external PNG sprites, SVG files, or 3D models.
- Performance: Keep update loops allocation-light and target 60 FPS on mid-range Android devices.
- Quota Hygiene: Make clean, modular edits under `lib/src/`. Do NOT run `flutter build` or `flutter run` automatically unless explicitly asked; running `dart analyze` once after edits is fine.

## Game Objectives & Match Rules
- **Primary Goal:** Outlast 15 AI bots in a 90-second shrinking-zone arena—win by being the **last survivor standing** OR holding **Rank #1 on the live leaderboard** when the 90-second timer reaches 0.
- **Spawn Immunity:** All entities start each match with 1.5 seconds of spawn immunity (high-contrast golden forcefield bubble around the entire orbital ring; cannot be knocked out, lose orbs in clashes/steals, or take danger-zone drain, while still free to move and collect loose orbs).
- **Growth & Survival Loop:** Collect loose floor orbs matching your current polarity to build a protective spinning ring (up to 24 orbs), steal matching orbs from rivals, and stay inside the shrinking safe zone (stepping outside drains 1 orb per second and eliminates entities at 0 orbs).
- **Combat Objective:** Eliminate rival bots by hitting their center core with an **opposite-polarity** orbiting orb or Ring Shotgun projectile. Knockouts credit the fair last-hit attacker, drop a burst of mixed Cyan/Magenta orbs, and boost leaderboard score.
- **Boss Crown Objective:** Defeating a slower, high-orb **Boss Giant** drops a massive loot shower (14 orbs) and transfers the **Crown buff (+15% movement speed)** to the killer, making them the top target for remaining hunters.
- **Loss Condition:** Your run ends immediately if an opposite-polarity enemy orb/projectile hits your core, or if the danger zone ticks while your ring is at 0 orbs.
- **Meta Objective:** Earn coins from final placement and knockouts to permanently upgrade Starting Orbs, Ring Spin Speed, and Magnet Pickup Radius, and unlock 6 procedural core skins.

## Game Modes (`lib/src/game_mode.dart`)
- **`GameMode.battleRoyale` (Default):** 16 competitors (Player + 7 Scavengers + 5 Hunters + 3 Boss Giants), 90s countdown, shrinking Danger Zone, no respawns. Win by being last survivor OR Rank #1 when timer hits 0.
- **`GameMode.survival` (Endless Survival):** Full open arena (Danger Zone disabled), count-up timer, no player respawn. Starts with 6 bots and escalates in waves every 25s (hard cap: 12 simultaneous bots for locked 60 FPS), spawning a Crowned Boss Giant every 45s. Eliminated bots are pruned from `_entities`, `_botControllers`, and `world` to prevent leaks over long runs.
- **`GameMode.team5v5` (5v5 Team Clash):** 2 teams of 5 (Player + 4 ally bots vs. 5 enemy bots), Danger Zone disabled, 90s match timer, 3-second respawn with 1.5s spawn immunity. First team to 25 KOs (or higher team KO count at 0s) wins.
- **Team vs. Polarity Visual Rule:** NEVER use Cyan or Magenta for team colors—those belong strictly to Polarity. Use **Team Gold (`#FFD54F`)** for Team 0 (player's team) and **Team Emerald (`#00E676`)** for Team 1 (enemy team), shown via subtle base team rings and nameplate accents (zero `MaskFilter.blur`). Teammates ignore orb clashes, orb steals, projectile hits, and core KOs (keeping only soft core separation).

## Core Mechanic: Polarity Flip + Ring Shotgun
- Player Core: A circular entity that can move freely in the arena and has an orbiting ring of small orbs.
- Two Polarities:
  - `Polarity.cyan` (`#00F0FF`)
  - `Polarity.magenta` (`#FF00AA`)
- Controls (Landscape Two-Thumb; mirrors cleanly when `leftHandedMode` is enabled):
  - Left 65% of screen: Floating virtual joystick to steer the player core smoothly with light inertia.
  - Bottom-right Button 1 (Tap): **FLIP** — instantly switches player core and orbiting ring between Cyan and Magenta (0.6s cooldown).
  - Bottom-right Button 2 (Hold & Release): **SHOTGUN** — holding expands orbital ring radius 2.0x and reduces movement speed by 35%; releasing fires ALL orbiting orbs radially outward as fast projectiles (leaving the ring empty).
- Collision Matrix (Applies to Player and Bots):
  - **Loose Floor Orb pickup:** Entities automatically magnetize and collect loose orbs matching their CURRENT polarity. Opposite-polarity loose orbs are ignored/gently nudged.
  - **Ring Orb vs. Enemy Ring Orb (Opposite Polarity):** Both orbs shatter on impact with spark particles.
  - **Ring Orb vs. Enemy Ring Orb (Same Polarity):** Steal mechanic — the faster/attacking ring steals 1 matching orb from the rival ring (apply a 0.35s per-entity steal cooldown so orbs don't rapidly ping-pong).
  - **Orb or Shotgun Projectile vs. Enemy Core (Opposite Polarity):** INSTANT KNOCKOUT! Eliminated entity explodes into loose orbs (mixed Cyan & Magenta) + coin reward.
  - **Orb or Shotgun Projectile vs. Enemy Core (Same Polarity):** Harmless bounce/knockback with a ripple effect (forces players to flip to the opposite color before finishing a target).

## App Flow, Menus & Persistence
- **Game States (`GameState`):** `menu`, `playing`, `paused`, `results`. App launches into `GameState.menu` over a live animated arena background (`player == null` until Play is tapped).
- **Landscape-First Symmetrical UI:** Every menu, shop, settings, and help overlay MUST fit compact landscape phones (720×360dp) without overflow. In `MainMenuOverlay`, the top-left stats pills (`CoinBadge` + Best Score/Rank) and top-right icon buttons (Help `?` + Settings `⚙`) must sit flush at equal outer margins with matching height (`36.0`)—never mix `Flexible` and `Spacer` in the same `Row`.
- **Translucent Main Menu Backdrop:** `MainMenuOverlay` must render a smooth translucent dark scrim (`GameConfig.voidColor` at ~`0.42–0.46` opacity, or a soft vertical translucent gradient—strictly NO `BackdropFilter`) over the live scrolling hex-grid and drifting orbs, with semi-translucent pills/buttons (`~0.76` opacity) so the arena motion shows cleanly behind high-contrast text.
- **Persistent Progression & Bot Difficulty (`StorageService`):** Save coins, per-mode records, 3 upgrades, 6 procedural skins, and user settings (Player Name, SFX, Screen Shake, Haptics, Left-Handed Controls, and `botDifficulty` — 5 discrete levels `0..4`: Chill, Easy, Normal, Smart, Ruthless, defaulting to `2` / Normal; preserved on `resetProgress()`).
- **Persistent Progression (`StorageService`):** Save coins, all-time high scores, best rank, matches played, 3 upgrades (Starting Orbs, Ring Spin Speed, Magnet Pickup Radius — 5 levels each), 6 procedural core skins, and user settings (Player Name, SFX, Screen Shake, Haptics, Left-Handed Controls), musicEnabled (bool, default true), sfxEnabled (bool, default true).
- **Copy & Tip Accuracy:** Keep all Help, Settings, and Mode tagline text strictly synced with `config.dart`, `game_mode.dart`, and `orbit_clash_game.dart`. Use `"16 Competitors"` (not `"16 Players"`) for offline bot modes, and label mode-specific rules explicitly.
- **No Blur in UI:** Never use `BackdropFilter` or heavy blur `BoxShadow` on menus/dialogs; use crisp dark translucent panels (`#0B0E1A` at ~90% opacity) with neon borders.
- **Results Scoring:** Freeze an immutable `MatchResult` before post-death orb cleanup; show Match Peak Score, All-Time High Score (with "NEW BEST" badge), Rank, KOs, Time Survived, and Coin breakdown (do NOT show raw orb count on the Results screen).

## Cloud Save, Ads & Support (Milestone 5)
- **Google Account Cloud Save (`CloudSyncService`):** Uses `firebase_core`, `firebase_auth`, `cloud_firestore`, and `google_sign_in` (v7 singleton API: `GoogleSignIn.instance.initialize()` once at startup, then `GoogleSignIn.instance.authenticate()`). App MUST run 100% offline/guest-only if unauthenticated or if Firebase is unavailable. Merging local + cloud saves is strictly non-destructive (keep max high scores, best non-zero rank, max upgrade levels, union of unlocked skins, max coins, and `isSupporter` OR-merged). Include an in-app **Delete Cloud Account** action (Google Play Account Deletion policy).
- **AdMob Policy & Placements (`AdService`):** Uses `google_mobile_ads` with official Android TEST unit IDs until release. NEVER ask players to "watch an ad to support the developer" (AdMob policy requires every rewarded ad to grant a clear in-game reward). Only show rewarded ad buttons when an ad is actually loaded. Skip forced interstitials whenever `storage.isSupporter == true`, offline, or if the player already watched a rewarded ad that match.
- **Support the Developer (`SupportService`):** Main Menu bottom-right button is **SUPPORT** (replacing **STORE**), opening a landscape Support the Developer modal backed by Google Play Billing (`in_app_purchase`) with 3 one-time non-consumable Supporter tiers (`orbit_supporter_tea`, `orbit_supporter_coffee`, `orbit_supporter_legend`) plus Restore Purchases and a `kDebugMode` test switch. Any Supporter tier permanently disables forced interstitial ads and displays a subtle Supporter heart badge.

## Flame Architecture & State Invariants (Do Not Break)
- **Off-Main-Thread Native Feedback & BGM:** On Android, ALL audio (`SoundPool` for SFX + `MediaPlayer` for looping BGM) and haptics (`Vibrator`) run on the dedicated native background `HandlerThread` via `MethodChannel('orbit_clash/feedback')` in `MainActivity.kt`. Synthesize BGM loops off the UI isolate (`Isolate.run`) and cache on disk. Pause BGM on app backgrounding (`WidgetsBindingObserver`) and fullscreen ads (`pauseForAd` / `resumeAfterAd`), and duck volume while paused in-game. Do NOT re-introduce `audioplayers`, `package:vibration`, synchronous UI-thread Binder calls, or `_hitStopTimer` simulation freezes.
- **No Per-Frame Blurs:** NEVER use `MaskFilter.blur`, `BackdropFilter`, or `saveLayer` inside per-frame `render()` loops or HUD widgets. Use layered translucent shapes or pre-baked `ui.Image` / `ui.Picture` caches for neon glows and backgrounds.
- **Allocation-Free Hot Paths:** Pre-allocate and reuse `Paint`, `Path`, `TextPainter`, and scratch `Vector2` objects outside `update()` and `render()`. Use `distanceToSquared()` and broad-phase checks before nested collision loops.
- **Throttled HUD Sync:** Never push leaderboard or timer updates to Flutter overlays every frame; throttle HUD `ValueNotifier` updates to at most 5 Hz (every 0.2s) or only on state change.
- **Single World Space:** ALL gameplay components (`ArenaBackground`, `OrbEntity`, `LooseOrb`, `ShotgunProjectile`, `DangerZone`, particles) MUST be added to `world` (`world.add(...)`), NEVER directly to the root `FlameGame`.
- **Camera Tracking:** Set `camera.viewfinder.anchor = Anchor.center` and call `camera.follow(player)` whenever a match starts or restarts; apply decaying camera shake cleanly around `FollowBehavior` (undo before `super.update(dt)`, re-apply after).
- **Single Coordinate Origin:** Use one consistent arena coordinate system everywhere (`(0, 0)` to `(2400, 2400)` with center `(1200, 1200)`) across movement clamping, orb spawning, bot steering, and `DangerZone`.
- **Single Source of Truth for Orbs:** `orbitingOrbs.length` must be the ONLY source of truth for an entity's orb count—never maintain a separate counter that can desync after shotgun firing, clashes, steals, or danger-zone drain.
- **Safe Mutation:** Never add/remove entities from a list while iterating over that same list during `update()` collision checks; collect removals first or iterate over a snapshot copy.

## Folder Architecture
- `lib/main.dart` — App entry, landscape lock, `GameWidget` with Flutter HUD/menu overlays.
- `lib/src/config.dart` — Constants, arena size (2400x2400), colors, speeds, tuning knobs, and `CoreSkinDef` metadata.
- `lib/src/orbit_clash_game.dart` — Main `FlameGame` class managing world, camera, match state, collisions, and overlays.
- `lib/src/components/` — `arena_background.dart`, `orb_entity.dart`, `orbiting_orb.dart`, `shotgun_projectile.dart`, `loose_orb.dart`, `bot_controller.dart`, `danger_zone.dart`, `particle_effects.dart`, `skin_renderer.dart`.
- `lib/src/services/` — `storage_service.dart`, `audio_service.dart`, `haptic_service.dart`, `ad_service.dart`, `iap_service.dart`, `cloud_sync_service.dart`, `ad_service.dart`, `support_service.dart`.
- `lib/src/ui/` — `main_menu_overlay.dart`, `controls_overlay.dart`, `match_hud.dart`, `help_overlay.dart`, `settings_overlay.dart`, `shop_overlay.dart`, `skin_preview.dart`.