import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';
import 'skin_preview.dart';

/// Compact match HUD overlay displaying:
/// - Top-left: 90s Match Timer, Survivors Alive (e.g. 16/16), and Pause button
/// - Top-right: Live Top-5 Leaderboard (orb count + knockouts)
/// - Bottom-center: Animated Kill Feed toast
class MatchHud extends StatelessWidget {
  const MatchHud({super.key, required this.game});

  final OrbitClashGame game;

  String _formatTime(double seconds) {
    final int clamped = seconds.ceil().clamp(0, 999);
    final int mins = clamped ~/ 60;
    final int secs = clamped % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Top-left: Timer + Survivors Alive + tappable Pause button.
          Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 16, top: 10),
              child: RepaintBoundary(
                child: Row(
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
                                text: _formatTime(remaining),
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
                                accent: alive <= 3
                                    ? const Color(0xFFFFD54F)
                                    : Colors.white,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _PauseHudButton(onTap: game.pauseMatch),
                  ],
                ),
              ),
            ),
          ),

          // Top-right: Live Top-5 Leaderboard.
          IgnorePointer(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 16, top: 10),
                child: RepaintBoundary(
                  child: ValueListenableBuilder<List<LeaderboardEntry>>(
                    valueListenable: game.leaderboardNotifier,
                    builder: (context, entries, _) {
                      return _LeaderboardCard(entries: entries);
                    },
                  ),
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
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _LeaderboardCard extends StatelessWidget {
  const _LeaderboardCard({required this.entries});

  final List<LeaderboardEntry> entries;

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
              const Icon(
                Icons.leaderboard_rounded,
                color: GameConfig.neonCyan,
                size: 12,
              ),
              const SizedBox(width: 5),
              Text(
                'TOP 5',
                style: GoogleFonts.orbitron(
                  color: GameConfig.neonCyan,
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.3,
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
            _LeaderboardRow(rank: i + 1, entry: entries[i]),
        ],
      ),
    );
  }
}

class _LeaderboardRow extends StatelessWidget {
  const _LeaderboardRow({required this.rank, required this.entry});

  final int rank;
  final LeaderboardEntry entry;

  @override
  Widget build(BuildContext context) {
    final bool isPlayer = entry.isPlayer;
    final Color polarityColor = entry.polarity.color;

    return Container(
      margin: const EdgeInsets.only(top: 2.5),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
      decoration: BoxDecoration(
        color: isPlayer
            ? GameConfig.neonCyan.withValues(alpha: 0.18)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: isPlayer
            ? Border.all(
                color: GameConfig.neonCyan.withValues(alpha: 0.7),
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
              color: polarityColor,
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
                color: isPlayer ? Colors.white : Colors.white.withValues(alpha: 0.85),
                fontSize: 9.0,
                fontWeight: isPlayer ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '${entry.score}',
            style: GoogleFonts.orbitron(
              color: isPlayer ? GameConfig.neonCyan : Colors.white70,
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

/// Modal overlay displayed when a match ends (Victory or Eliminated).
class MatchEndOverlay extends StatelessWidget {
  const MatchEndOverlay({super.key, required this.game});

  final OrbitClashGame game;

  String _formatSurvived(double seconds) {
    final int s = seconds.round().clamp(0, 999);
    final int mins = s ~/ 60;
    final int rem = s % 60;
    return '$mins:${rem.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MatchResult?>(
      valueListenable: game.matchResultNotifier,
      builder: (context, result, _) {
        if (result == null) return const SizedBox.shrink();

        final bool victory = result.isVictory;
        final Color accent = victory
            ? const Color(0xFFFFD54F)
            : GameConfig.neonMagenta;
        final String title = victory
            ? 'VICTORY!'
            : (result.timerExpired
                  ? 'TIME UP!'
                  : 'ELIMINATED');
        final String subtitle = victory
            ? (result.wonByLastStanding
                  ? 'LAST ORB STANDING'
                  : '#1 ON THE LEADERBOARD')
            : 'FINISHED #${result.finalRank} OF ${GameConfig.totalCompetitors}';

        return Container(
          color: const Color(0xB0060811),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Container(
                  width: 468,
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  decoration: BoxDecoration(
                    color: GameConfig.backgroundColor.withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: accent, width: 2.0),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Title header row
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            victory
                                ? Icons.emoji_events_rounded
                                : Icons.dangerous_rounded,
                            color: accent,
                            size: 32,
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    title,
                                    style: GoogleFonts.orbitron(
                                      color: Colors.white,
                                      fontSize: 21,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 1.8,
                                    ),
                                  ),
                                  if (result.isNewHighScore) ...[
                                    const SizedBox(width: 8),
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
                                ],
                              ),
                              Text(
                                subtitle,
                                style: GoogleFonts.orbitron(
                                  color: accent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Coins earned breakdown strip
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x1FFFD54F),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0xFFFFD54F).withValues(alpha: 0.7),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.monetization_on_rounded,
                              color: Color(0xFFFFD54F),
                              size: 20,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '+${result.totalCoinsEarned} COINS',
                              style: GoogleFonts.orbitron(
                                color: const Color(0xFFFFE58A),
                                fontSize: 13.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                'Placement +${result.placementCoins}  •  KOs +${result.koCoins}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.orbitron(
                                  color: Colors.white70,
                                  fontSize: 9.2,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Stats row
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _EndStatTile(
                            label: 'RANK',
                            value: '#${result.finalRank}',
                          ),
                          _EndStatTile(
                            label: 'SCORE',
                            value: '${result.peakScore}',
                          ),
                          _EndStatTile(
                            label: 'HIGH SCORE',
                            value: '${result.highScore}',
                            valueColor: result.isNewHighScore
                                ? const Color(0xFFFFD54F)
                                : Colors.white,
                          ),
                          _EndStatTile(
                            label: 'KOs',
                            value: '${result.knockouts}',
                          ),
                          _EndStatTile(
                            label: 'SURVIVED',
                            value: _formatSurvived(result.timeSurvived),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Action buttons: MAIN MENU & PLAY AGAIN
                      Row(
                        children: [
                          Expanded(
                            child: SizedBox(
                              height: 42,
                              child: OutlinedButton.icon(
                                onPressed: game.returnToMenu,
                                icon: const Icon(Icons.home_rounded, size: 17),
                                label: Text(
                                  'MAIN MENU',
                                  style: GoogleFonts.orbitron(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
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
                              height: 42,
                              child: ElevatedButton.icon(
                                onPressed: game.restartMatch,
                                icon: const Icon(Icons.replay_rounded, size: 18),
                                label: Text(
                                  'PLAY AGAIN',
                                  style: GoogleFonts.orbitron(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2,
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
      },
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
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: GoogleFonts.orbitron(
            color: Colors.white54,
            fontSize: 8.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
          ),
        ),
      ],
    );
  }
}
