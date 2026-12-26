import 'dart:math' as math;

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_mode.dart';
import '../orbit_clash_game.dart';
import 'skin_preview.dart';

/// Compact mode-aware match HUD overlay supporting Battle Royale, Endless
/// Survival, and 5v5 Team Clash on 720x360dp landscape screens with zero blur.
class MatchHud extends StatelessWidget {
  const MatchHud({super.key, required this.game});

  final OrbitClashGame game;

  String _formatCountdown(double seconds) {
    final int clamped = seconds.ceil().clamp(0, 5999);
    final int mins = clamped ~/ 60;
    final int secs = clamped % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String _formatElapsed(double seconds) {
    final int clamped = seconds.floor().clamp(0, 5999);
    final int mins = clamped ~/ 60;
    final int secs = clamped % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<GameMode>(
      valueListenable: game.activeModeNotifier,
      builder: (context, mode, _) {
        return SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Top-left cluster (mode-specific).
              Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16, top: 10),
                  child: RepaintBoundary(
                    child: switch (mode) {
                      GameMode.battleRoyale => _buildBrTopLeft(),
                      GameMode.survival => _buildSurvivalTopLeft(),
                      GameMode.team5v5 => _buildTeam5v5TopLeft(),
                    },
                  ),
                ),
              ),

              // Top-center scoreboard pill for 5v5 Team Clash.
              if (mode == GameMode.team5v5)
                IgnorePointer(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: RepaintBoundary(
                        child: _TeamScoreboardPill(game: game),
                      ),
                    ),
                  ),
                ),

              // Top-right card (mode-specific).
              IgnorePointer(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 16, top: 10),
                    child: RepaintBoundary(
                      child: mode == GameMode.survival
                          ? _SurvivalStatusCard(game: game)
                          : ValueListenableBuilder<List<LeaderboardEntry>>(
                              valueListenable: game.leaderboardNotifier,
                              builder: (context, entries, _) {
                                return _LeaderboardCard(
                                  entries: entries,
                                  isTeamMode: mode == GameMode.team5v5,
                                );
                              },
                            ),
                    ),
                  ),
                ),
              ),

              // Non-blocking respawn countdown pill in 5v5.
              if (mode == GameMode.team5v5)
                IgnorePointer(
                  child: Align(
                    alignment: const Alignment(0, -0.18),
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<double>(
                        valueListenable: game.playerRespawnTimerNotifier,
                        builder: (context, remaining, _) {
                          if (remaining <= 0.0) {
                            return const SizedBox.shrink();
                          }
                          final int secs = remaining.ceil().clamp(1, 9);
                          return _RespawnCountdownPill(seconds: secs);
                        },
                      ),
                    ),
                  ),
                ),

              // Bottom-center: Kill feed toast.
              IgnorePointer(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<KillFeedMessage?>(
                        valueListenable: game.killFeedNotifier,
                        builder: (context, message, _) {
                          return AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            transitionBuilder: (child, anim) {
                              return FadeTransition(
                                opacity: anim,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, 0.35),
                                    end: Offset.zero,
                                  ).animate(anim),
                                  child: child,
                                ),
                              );
                            },
                            child: message == null
                                ? const SizedBox.shrink()
                                : _KillFeedToast(
                                    key: ValueKey<int>(message.id),
                                    message: message,
                                  ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBrTopLeft() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<double>(
                valueListenable: game.matchTimeRemainingNotifier,
                builder: (context, remaining, _) {
                  final bool urgent = remaining <= 15.0;
                  final accent = urgent
                      ? GameConfig.zoneEdgeColor
                      : GameConfig.neonCyan;
                  return _HudStatPill(
                    icon: Icons.timer_rounded,
                    text: _formatCountdown(remaining),
                    accent: accent,
                    pulseBorder: urgent,
                  );
                },
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder<int>(
                valueListenable: game.aliveCountNotifier,
                builder: (context, alive, _) {
                  return _HudStatPill(
                    icon: Icons.group_rounded,
                    text: '$alive/${GameConfig.totalCompetitors}',
                    accent: alive <= 3 ? const Color(0xFFFFD54F) : Colors.white,
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _PauseHudButton(onTap: game.pauseMatch),
      ],
    );
  }

  Widget _buildSurvivalTopLeft() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder<double>(
                valueListenable: game.survivalElapsedNotifier,
                builder: (context, elapsed, _) {
                  return _HudStatPill(
                    icon: Icons.timer_rounded,
                    text: _formatElapsed(elapsed),
                    accent: GameConfig.neonCyan,
                  );
                },
              ),
              const SizedBox(width: 7),
              ValueListenableBuilder<int>(
                valueListenable: game.survivalWaveNotifier,
                builder: (context, wave, _) {
                  return _HudStatPill(
                    icon: Icons.waves_rounded,
                    text: 'WAVE $wave',
                    accent: GameConfig.neonMagenta,
                  );
                },
              ),
              const SizedBox(width: 7),
              ValueListenableBuilder<int>(
                valueListenable: game.playerKnockoutsNotifier,
                builder: (context, kos, _) {
                  return _HudStatPill(
                    icon: Icons.bolt_rounded,
                    text: 'KO $kos',
                    accent: const Color(0xFFFFD54F),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _PauseHudButton(onTap: game.pauseMatch),
      ],
    );
  }

  Widget _buildTeam5v5TopLeft() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: ValueListenableBuilder<double>(
            valueListenable: game.matchTimeRemainingNotifier,
            builder: (context, remaining, _) {
              final bool urgent = remaining <= 15.0;
              final accent = urgent
                  ? GameConfig.zoneEdgeColor
                  : const Color(0xFFFFD54F);
              return _HudStatPill(
                icon: Icons.timer_rounded,
                text: _formatCountdown(remaining),
                accent: accent,
                pulseBorder: urgent,
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        _PauseHudButton(onTap: game.pauseMatch),
      ],
    );
  }
}

class _PauseHudButton extends StatelessWidget {
  const _PauseHudButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 34,
          height: 30,
          decoration: BoxDecoration(
            color: GameConfig.backgroundColor.withValues(alpha: 0.84),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.45),
              width: 1.4,
            ),
          ),
          child: const Icon(
            Icons.pause_rounded,
            color: Colors.white,
            size: 18,
          ),
        ),
      ),
    );
  }
}

class _HudStatPill extends StatelessWidget {
  const _HudStatPill({
    required this.icon,
    required this.text,
    required this.accent,
    this.pulseBorder = false,
  });

  final IconData icon;
  final String text;
  final Color accent;
  final bool pulseBorder;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: pulseBorder
            ? accent.withValues(alpha: 0.22)
            : GameConfig.backgroundColor.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: accent.withValues(alpha: pulseBorder ? 0.95 : 0.58),
          width: pulseBorder ? 1.8 : 1.4,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: accent, size: 14),
          const SizedBox(width: 5),
          Text(
            text,
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
            ),
          ),
        ],
      ),
    );
  }
}

class _SurvivalStatusCard extends StatelessWidget {
  const _SurvivalStatusCard({required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 148,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: GameConfig.neonMagenta.withValues(alpha: 0.65),
          width: 1.3,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.local_fire_department_rounded,
                color: GameConfig.neonMagenta,
                size: 13,
              ),
              const SizedBox(width: 4),
              Text(
                'SURVIVAL',
                style: GoogleFonts.orbitron(
                  color: GameConfig.neonMagenta,
                  fontSize: 9.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ValueListenableBuilder<int>(
            valueListenable: game.playerScoreNotifier,
            builder: (context, score, _) {
              final int savedBest = game.storage.survivalHighScore;
              final bool beatingBest = score > savedBest && score > 0;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _CompactMetricRow(
                    label: 'SCORE',
                    value: '$score',
                    valueColor: beatingBest
                        ? const Color(0xFFFFD54F)
                        : GameConfig.neonCyan,
                  ),
                  const SizedBox(height: 3),
                  _CompactMetricRow(
                    label: 'BEST',
                    value: '${math.max(score, savedBest)}',
                    valueColor: beatingBest
                        ? const Color(0xFFFFD54F)
                        : Colors.white70,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 3),
          ValueListenableBuilder<int>(
            valueListenable: game.aliveCountNotifier,
            builder: (context, alive, _) {
              final int botsAlive = math.max(0, alive - 1);
              return _CompactMetricRow(
                label: 'BOTS ALIVE',
                value: '$botsAlive',
                valueColor: Colors.white,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CompactMetricRow extends StatelessWidget {
  const _CompactMetricRow({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: Colors.white60,
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.orbitron(
            color: valueColor,
            fontSize: 11,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _TeamScoreboardPill extends StatelessWidget {
  const _TeamScoreboardPill({required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    final int target = gameModeConfig(GameMode.team5v5).targetTeamKos;
    final Color gold = TeamSide.gold.color;
    final Color emerald = TeamSide.emerald.color;

    return ValueListenableBuilder<int>(
      valueListenable: game.teamGoldKosNotifier,
      builder: (context, goldKos, _) {
        return ValueListenableBuilder<int>(
          valueListenable: game.teamEmeraldKosNotifier,
          builder: (context, emeraldKos, _) {
            final double goldFrac = (goldKos / target).clamp(0.0, 1.0);
            final double emeraldFrac = (emeraldKos / target).clamp(0.0, 1.0);

            return Container(
              width: 242,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: GameConfig.backgroundColor.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25),
                  width: 1.3,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: gold,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'GOLD',
                            style: GoogleFonts.orbitron(
                              color: gold,
                              fontSize: 9.0,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.8,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '$goldKos',
                            style: GoogleFonts.orbitron(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '/$target',
                        style: GoogleFonts.orbitron(
                          color: Colors.white54,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$emeraldKos',
                            style: GoogleFonts.orbitron(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'EMERALD',
                            style: GoogleFonts.orbitron(
                              color: emerald,
                              fontSize: 9.0,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: emerald,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 4,
                          alignment: Alignment.centerLeft,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: FractionallySizedBox(
                            widthFactor: goldFrac,
                            child: Container(
                              decoration: BoxDecoration(
                                color: gold,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Container(
                          height: 4,
                          alignment: Alignment.centerRight,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: FractionallySizedBox(
                            widthFactor: emeraldFrac,
                            child: Container(
                              decoration: BoxDecoration(
                                color: emerald,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _RespawnCountdownPill extends StatelessWidget {
  const _RespawnCountdownPill({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: TeamSide.gold.color.withValues(alpha: 0.90),
          width: 1.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.refresh_rounded,
            color: TeamSide.gold.color,
            size: 18,
          ),
          const SizedBox(width: 8),
          Text(
            'ELIMINATED — RESPAWNING IN $seconds...',
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _LeaderboardCard extends StatelessWidget {
  const _LeaderboardCard({
    required this.entries,
    this.isTeamMode = false,
  });

  final List<LeaderboardEntry> entries;
  final bool isTeamMode;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 174,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: GameConfig.hexHighlightColor.withValues(alpha: 0.9),
          width: 1.3,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.leaderboard_rounded,
                color: isTeamMode ? TeamSide.gold.color : GameConfig.neonCyan,
                size: 12,
              ),
              const SizedBox(width: 5),
              Text(
                isTeamMode ? 'TOP 5 CLASH' : 'TOP 5',
                style: GoogleFonts.orbitron(
                  color: isTeamMode ? TeamSide.gold.color : GameConfig.neonCyan,
                  fontSize: 9.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
              const Spacer(),
              Text(
                'PTS',
                style: GoogleFonts.orbitron(
                  color: Colors.white54,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (int i = 0; i < entries.length; i++)
            _LeaderboardRow(
              rank: i + 1,
              entry: entries[i],
              isTeamMode: isTeamMode,
            ),
        ],
      ),
    );
  }
}

class _LeaderboardRow extends StatelessWidget {
  const _LeaderboardRow({
    required this.rank,
    required this.entry,
    required this.isTeamMode,
  });

  final int rank;
  final LeaderboardEntry entry;
  final bool isTeamMode;

  @override
  Widget build(BuildContext context) {
    final bool isPlayer = entry.isPlayer;
    final Color dotColor = isTeamMode && entry.team != null
        ? entry.team!.color
        : entry.polarity.color;
    final Color highlightColor = isTeamMode && entry.team != null
        ? entry.team!.color
        : GameConfig.neonCyan;

    return Container(
      margin: const EdgeInsets.only(top: 2.5),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
      decoration: BoxDecoration(
        color: isPlayer
            ? highlightColor.withValues(alpha: 0.18)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: isPlayer
            ? Border.all(
                color: highlightColor.withValues(alpha: 0.72),
                width: 1.0,
              )
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            child: Text(
              '$rank',
              style: GoogleFonts.orbitron(
                color: rank == 1 ? const Color(0xFFFFD54F) : Colors.white60,
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: dotColor,
            ),
          ),
          const SizedBox(width: 5),
          if (entry.hasCrown) ...[
            const Icon(
              Icons.workspace_premium_rounded,
              color: Color(0xFFFFD54F),
              size: 11,
            ),
            const SizedBox(width: 2),
          ],
          Expanded(
            child: Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.orbitron(
                color: isPlayer
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.85),
                fontSize: 9.0,
                fontWeight: isPlayer ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '${entry.score}',
            style: GoogleFonts.orbitron(
              color: isPlayer ? highlightColor : Colors.white70,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _KillFeedToast extends StatelessWidget {
  const _KillFeedToast({super.key, required this.message});

  final KillFeedMessage message;

  @override
  Widget build(BuildContext context) {
    final accent = message.accentColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accent.withValues(alpha: 0.85), width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            message.isCrownEvent
                ? Icons.workspace_premium_rounded
                : Icons.flash_on_rounded,
            color: accent,
            size: 15,
          ),
          const SizedBox(width: 6),
          Text(
            message.text,
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pause modal overlay shown when tapping the HUD Pause button.
class PauseOverlay extends StatelessWidget {
  const PauseOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    return NeonModalShell(
      title: 'PAUSED',
      icon: Icons.pause_circle_outline_rounded,
      accent: GameConfig.neonCyan,
      maxWidth: 420,
      maxHeight: 250,
      onClose: game.resumeMatch,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _PauseActionButton(
                    icon: Icons.play_arrow_rounded,
                    label: 'RESUME',
                    accent: GameConfig.neonCyan,
                    filled: true,
                    onTap: game.resumeMatch,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PauseActionButton(
                    icon: Icons.help_outline_rounded,
                    label: 'HOW TO PLAY',
                    accent: Colors.white70,
                    onTap: game.openHelp,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _PauseActionButton(
                    icon: Icons.settings_rounded,
                    label: 'SETTINGS',
                    accent: GameConfig.neonCyan,
                    onTap: game.openSettings,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PauseActionButton(
                    icon: Icons.home_rounded,
                    label: 'QUIT TO MENU',
                    accent: GameConfig.neonMagenta,
                    onTap: game.returnToMenu,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PauseActionButton extends StatelessWidget {
  const _PauseActionButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: filled
              ? accent
              : Colors.white.withValues(alpha: 0.06),
          foregroundColor: filled ? GameConfig.voidColor : Colors.white,
          side: filled
              ? BorderSide.none
              : BorderSide(color: accent.withValues(alpha: 0.72), width: 1.4),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          elevation: 0,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: filled ? GameConfig.voidColor : accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.orbitron(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Mode-aware modal overlay displayed when a match ends.
class MatchEndOverlay extends StatelessWidget {
  const MatchEndOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MatchResult?>(
      valueListenable: game.matchResultNotifier,
      builder: (context, result, _) {
        if (result == null) return const SizedBox.shrink();
        return _MatchEndCard(
          key: ObjectKey(result),
          game: game,
          result: result,
        );
      },
    );
  }
}

class _MatchEndCard extends StatefulWidget {
  const _MatchEndCard({
    super.key,
    required this.game,
    required this.result,
  });

  final OrbitClashGame game;
  final MatchResult result;

  @override
  State<_MatchEndCard> createState() => _MatchEndCardState();
}

class _MatchEndCardState extends State<_MatchEndCard> {
  bool _doubleCoinsClaimed = false;
  bool _isClaimingDouble = false;
  bool _isLeaving = false;

  String _formatSurvived(double seconds) {
    final int s = seconds.round().clamp(0, 5999);
    final int mins = s ~/ 60;
    final int rem = s % 60;
    return '$mins:${rem.toString().padLeft(2, '0')}';
  }

  Future<void> _onClaimDoubleCoins() async {
    if (_isClaimingDouble || _doubleCoinsClaimed || _isLeaving) return;
    setState(() {
      _isClaimingDouble = true;
    });
    final bool earned = await widget.game.claimDoubleCoins(widget.result);
    if (!mounted) return;
    setState(() {
      _isClaimingDouble = false;
      if (earned) {
        _doubleCoinsClaimed = true;
      }
    });
  }

  Future<void> _onMainMenu() async {
    if (_isLeaving || _isClaimingDouble) return;
    setState(() {
      _isLeaving = true;
    });
    await widget.game.leaveResultsToMenu();
  }

  Future<void> _onPlayAgain() async {
    if (_isLeaving || _isClaimingDouble) return;
    setState(() {
      _isLeaving = true;
    });
    await widget.game.leaveResultsAndRestart();
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final GameMode mode = result.mode;
    final bool victory = result.isVictory;
    final Color modeAccent = mode.accentColor;

    final Color accent;
    final IconData headerIcon;
    final String title;
    final String subtitle;
    final String coinsDetail;
    final List<Widget> statTiles;

    switch (mode) {
      case GameMode.battleRoyale:
        accent = victory ? const Color(0xFFFFD54F) : GameConfig.neonMagenta;
        headerIcon = victory
            ? Icons.emoji_events_rounded
            : Icons.dangerous_rounded;
        title = victory
            ? 'VICTORY!'
            : (result.timerExpired ? 'TIME UP!' : 'ELIMINATED');
        subtitle = victory
            ? (result.wonByLastStanding
                  ? 'LAST ORB STANDING'
                  : '#1 ON THE LEADERBOARD')
            : 'FINISHED #${result.finalRank} OF ${GameConfig.totalCompetitors}';
        coinsDetail =
            'Placement +${result.placementCoins}  •  KOs +${result.koCoins}';
        statTiles = [
          _EndStatTile(label: 'RANK', value: '#${result.finalRank}'),
          _EndStatTile(label: 'SCORE', value: '${result.peakScore}'),
          _EndStatTile(
            label: 'HIGH SCORE',
            value: '${result.highScore}',
            valueColor: result.isNewHighScore
                ? const Color(0xFFFFD54F)
                : Colors.white,
          ),
          _EndStatTile(label: 'KOs', value: '${result.knockouts}'),
          _EndStatTile(
            label: 'SURVIVED',
            value: _formatSurvived(result.timeSurvived),
          ),
        ];

      case GameMode.survival:
        accent = result.isNewHighScore
            ? const Color(0xFFFFD54F)
            : GameConfig.neonMagenta;
        headerIcon = result.isNewHighScore
            ? Icons.workspace_premium_rounded
            : Icons.local_fire_department_rounded;
        title = result.isNewHighScore ? 'NEW RECORD!' : 'RUN COMPLETE';
        subtitle = 'REACHED WAVE ${result.waveReached ?? 1}';
        coinsDetail =
            'Time +${result.placementCoins}  •  KOs +${result.koCoins}';
        statTiles = [
          _EndStatTile(
            label: 'WAVE',
            value: '${result.waveReached ?? 1}',
            valueColor: GameConfig.neonMagenta,
          ),
          _EndStatTile(label: 'SCORE', value: '${result.peakScore}'),
          _EndStatTile(
            label: 'HIGH SCORE',
            value: '${result.highScore}',
            valueColor: result.isNewHighScore
                ? const Color(0xFFFFD54F)
                : Colors.white,
          ),
          _EndStatTile(label: 'KOs', value: '${result.knockouts}'),
          _EndStatTile(
            label: 'SURVIVED',
            value: _formatSurvived(result.timeSurvived),
          ),
        ];

      case GameMode.team5v5:
        final int goldKos = result.teamGoldKos ?? 0;
        final int emeraldKos = result.teamEmeraldKos ?? 0;
        accent = victory ? TeamSide.gold.color : TeamSide.emerald.color;
        headerIcon = victory
            ? Icons.emoji_events_rounded
            : Icons.shield_rounded;
        title = victory ? 'TEAM GOLD WINS!' : 'TEAM EMERALD WINS!';
        subtitle = result.timerExpired
            ? 'TIME UP  •  FINAL SCORE'
            : 'FIRST TO ${gameModeConfig(GameMode.team5v5).targetTeamKos} KOs';
        coinsDetail =
            'Match +${result.placementCoins}  •  KOs +${result.koCoins}';
        statTiles = [
          _EndStatTile(
            label: 'GOLD',
            value: '$goldKos',
            valueColor: TeamSide.gold.color,
          ),
          _EndStatTile(
            label: 'EMERALD',
            value: '$emeraldKos',
            valueColor: TeamSide.emerald.color,
          ),
          _EndStatTile(label: 'YOUR SCORE', value: '${result.peakScore}'),
          _EndStatTile(label: 'YOUR KOs', value: '${result.knockouts}'),
          _EndStatTile(
            label: 'TIME',
            value: _formatSurvived(result.timeSurvived),
          ),
        ];
    }

    final int displayedCoins = _doubleCoinsClaimed
        ? result.totalCoinsEarned * 2
        : result.totalCoinsEarned;
    final String displayedDetail = _doubleCoinsClaimed
        ? '$coinsDetail  •  2X BONUS'
        : coinsDetail;
    final adService = widget.game.adService;

    return Container(
      color: const Color(0xB0060811),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Container(
              width: 492,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: GameConfig.backgroundColor.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: accent, width: 2.0),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Mode badge pill at top of results card
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: modeAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: modeAccent.withValues(alpha: 0.65),
                        width: 1.1,
                      ),
                    ),
                    child: Text(
                      mode.title.toUpperCase(),
                      style: GoogleFonts.orbitron(
                        color: modeAccent,
                        fontSize: 8.6,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),

                  // Title header row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(headerIcon, color: accent, size: 28),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 2,
                              children: [
                                Text(
                                  title,
                                  style: GoogleFonts.orbitron(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                                if (result.isNewHighScore)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x33FFD54F),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: const Color(0xFFFFD54F),
                                        width: 1.1,
                                      ),
                                    ),
                                    child: Text(
                                      'NEW BEST',
                                      style: GoogleFonts.orbitron(
                                        color: const Color(0xFFFFD54F),
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              subtitle,
                              style: GoogleFonts.orbitron(
                                color: accent,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),

                  // Coins earned breakdown strip
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1FFFD54F),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xFFFFD54F).withValues(alpha: 0.72),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.monetization_on_rounded,
                          color: Color(0xFFFFD54F),
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '+$displayedCoins COINS',
                          style: GoogleFonts.orbitron(
                            color: const Color(0xFFFFE58A),
                            fontSize: 12.6,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            displayedDetail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.orbitron(
                              color: Colors.white70,
                              fontSize: 8.8,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 9),

                  // Mode-specific stat tiles (never shows raw orb count).
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: statTiles,
                  ),
                  const SizedBox(height: 10),

                  // Optional rewarded 2x coins button / claimed badge.
                  if (result.totalCoinsEarned > 0 && _doubleCoinsClaimed) ...[
                    Container(
                      width: double.infinity,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0x2200E676),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: const Color(0xFF00E676),
                          width: 1.4,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF00E676),
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '2X CLAIMED!',
                            style: GoogleFonts.orbitron(
                              color: const Color(0xFF69F0AE),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ] else if (result.totalCoinsEarned > 0 &&
                      adService != null) ...[
                    ValueListenableBuilder<bool>(
                      valueListenable: adService.rewardedReadyNotifier,
                      builder: (context, ready, _) {
                        if (!ready && !_isClaimingDouble) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: SizedBox(
                            width: double.infinity,
                            height: 38,
                            child: ElevatedButton.icon(
                              onPressed: (_isClaimingDouble || _isLeaving)
                                  ? null
                                  : _onClaimDoubleCoins,
                              icon: const Icon(
                                Icons.play_circle_filled_rounded,
                                size: 18,
                              ),
                              label: Text(
                                _isClaimingDouble
                                    ? 'LOADING AD...'
                                    : 'WATCH AD • +${result.totalCoinsEarned} COINS (2X)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.orbitron(
                                  fontSize: 10.2,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFFD54F),
                                foregroundColor: GameConfig.voidColor,
                                disabledBackgroundColor: const Color(
                                  0xFFFFD54F,
                                ).withValues(alpha: 0.5),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                elevation: 0,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],

                  // Action buttons: MAIN MENU & PLAY AGAIN
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: OutlinedButton.icon(
                            onPressed: _isLeaving ? null : _onMainMenu,
                            icon: const Icon(Icons.home_rounded, size: 17),
                            label: Text(
                              'MAIN MENU',
                              style: GoogleFonts.orbitron(
                                fontSize: 11.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.1,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.4),
                                width: 1.4,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: ElevatedButton.icon(
                            onPressed: _isLeaving ? null : _onPlayAgain,
                            icon: const Icon(Icons.replay_rounded, size: 18),
                            label: Text(
                              'PLAY AGAIN',
                              style: GoogleFonts.orbitron(
                                fontSize: 11.2,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.1,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: victory
                                  ? const Color(0xFFFFD54F)
                                  : GameConfig.neonCyan,
                              foregroundColor: GameConfig.voidColor,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              elevation: 0,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EndStatTile extends StatelessWidget {
  const _EndStatTile({
    required this.label,
    required this.value,
    this.valueColor = Colors.white,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: GoogleFonts.orbitron(
            color: valueColor,
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.orbitron(
            color: Colors.white54,
            fontSize: 8.2,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
          ),
        ),
      ],
    );
  }
}
