import 'dart:async';

import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';

/// Compact, zero-blur landscape modal offering a one-time rewarded revive.
///
/// Auto-proceeds to Results when the 5-second countdown completes; pauses the
/// countdown immediately while the user is watching the rewarded ad.
class ReviveOverlay extends StatefulWidget {
  const ReviveOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  State<ReviveOverlay> createState() => _ReviveOverlayState();
}

class _ReviveOverlayState extends State<ReviveOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _countdownController;
  bool _isActing = false;

  @override
  void initState() {
    super.initState();
    _countdownController = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: (GameConfig.reviveCountdownSeconds * 1000).round(),
      ),
    );
    _countdownController.addStatusListener((status) {
      if (status == AnimationStatus.completed && !_isActing && mounted) {
        _decline();
      }
    });
    _countdownController.forward();
  }

  @override
  void dispose() {
    _countdownController.dispose();
    super.dispose();
  }

  void _decline() {
    if (_isActing) return;
    _isActing = true;
    _countdownController.stop();
    widget.game.declineRevive();
  }

  Future<void> _watchAdAndRevive() async {
    if (_isActing) return;
    setState(() {
      _isActing = true;
    });
    _countdownController.stop();
    await widget.game.attemptReviveAd();
  }

  @override
  Widget build(BuildContext context) {
    const Color accentGold = Color(0xFFFFD54F);

    return Container(
      color: const Color(0xB8060811),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Container(
              width: 446,
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
              decoration: BoxDecoration(
                color: GameConfig.backgroundColor.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: accentGold, width: 2.0),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.shield_rounded,
                        color: accentGold,
                        size: 28,
                      ),
                      const SizedBox(width: 9),
                      Flexible(
                        child: Text(
                          'SECOND CHANCE?',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.orbitron(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Respawn inside the safe zone with ${GameConfig.reviveStartingOrbs} orbs & ${GameConfig.reviveImmunityDuration.toStringAsFixed(1)}s shield',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.orbitron(
                      color: Colors.white70,
                      fontSize: 9.6,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Smooth 5-second countdown progress bar
                  AnimatedBuilder(
                    animation: _countdownController,
                    builder: (context, _) {
                      final double remaining =
                          (1.0 - _countdownController.value).clamp(0.0, 1.0);
                      final int secs =
                          (remaining * GameConfig.reviveCountdownSeconds)
                              .ceil()
                              .clamp(0, 5);
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              height: 7,
                              width: double.infinity,
                              color: Colors.white.withValues(alpha: 0.12),
                              alignment: Alignment.centerLeft,
                              child: FractionallySizedBox(
                                widthFactor: remaining,
                                child: Container(
                                  color: remaining <= 0.30
                                      ? GameConfig.zoneEdgeColor
                                      : accentGold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _isActing ? 'LOADING AD...' : '${secs}s REMAINING',
                            style: GoogleFonts.orbitron(
                              color: remaining <= 0.30
                                  ? GameConfig.zoneEdgeColor
                                  : accentGold,
                              fontSize: 9.2,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),

                  // Primary rewarded revive CTA
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: _isActing ? null : _watchAdAndRevive,
                      icon: const Icon(
                        Icons.play_circle_filled_rounded,
                        size: 20,
                      ),
                      label: Text(
                        'WATCH AD — REVIVE (6 ORBS + SHIELD)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.orbitron(
                          fontSize: 10.6,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.9,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentGold,
                        foregroundColor: GameConfig.voidColor,
                        disabledBackgroundColor:
                            accentGold.withValues(alpha: 0.45),
                        disabledForegroundColor:
                            GameConfig.voidColor.withValues(alpha: 0.7),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Secondary decline button
                  SizedBox(
                    height: 34,
                    child: TextButton(
                      onPressed: _isActing ? null : _decline,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'NO THANKS',
                        style: GoogleFonts.orbitron(
                          fontSize: 10.2,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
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
