import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_mode.dart';
import '../orbit_clash_game.dart';
import 'skin_preview.dart';

/// Compact tabbed How to Play modal designed for landscape 720x360dp screens.
class HelpOverlay extends StatefulWidget {
  const HelpOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  State<HelpOverlay> createState() => _HelpOverlayState();
}

class _HelpOverlayState extends State<HelpOverlay> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return NeonModalShell(
      title: 'HOW TO PLAY',
      icon: Icons.help_outline_rounded,
      accent: GameConfig.neonCyan,
      maxWidth: 620,
      maxHeight: 326,
      onClose: widget.game.closeHelp,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          children: [
            // Compact tab bar
            Row(
              children: [
                _HelpTab(
                  label: 'CONTROLS',
                  icon: Icons.sports_esports_rounded,
                  selected: _tab == 0,
                  accent: GameConfig.neonCyan,
                  onTap: () {
                    widget.game.playUiTap();
                    setState(() => _tab = 0);
                  },
                ),
                const SizedBox(width: 8),
                _HelpTab(
                  label: 'POLARITY',
                  icon: Icons.sync_rounded,
                  selected: _tab == 1,
                  accent: GameConfig.neonMagenta,
                  onTap: () {
                    widget.game.playUiTap();
                    setState(() => _tab = 1);
                  },
                ),
                const SizedBox(width: 8),
                _HelpTab(
                  label: 'RULES',
                  icon: Icons.emoji_events_rounded,
                  selected: _tab == 2,
                  accent: const Color(0xFFFFD54F),
                  onTap: () {
                    widget.game.playUiTap();
                    setState(() => _tab = 2);
                  },
                ),
                const SizedBox(width: 8),
                _HelpTab(
                  label: 'MODES',
                  icon: Icons.layers_rounded,
                  selected: _tab == 3,
                  accent: TeamSide.emerald.color,
                  onTap: () {
                    widget.game.playUiTap();
                    setState(() => _tab = 3);
                  },
                ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                child: switch (_tab) {
                  0 => const _ControlsTab(),
                  1 => const _PolarityTab(),
                  2 => const _MatchRulesTab(),
                  _ => const _ModesTab(),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HelpTab extends StatelessWidget {
  const _HelpTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 34,
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.20)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selected ? accent : Colors.white24,
                width: selected ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: selected ? accent : Colors.white60,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.orbitron(
                      color: selected ? Colors.white : Colors.white60,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlsTab extends StatelessWidget {
  const _ControlsTab();

  @override
  Widget build(BuildContext context) {
    return const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _InfoCard(
            icon: Icons.gamepad_rounded,
            accent: GameConfig.neonCyan,
            title: 'STEER',
            body:
                'Drag anywhere on the left 65% of the screen to spawn a floating joystick. Swap sides anytime with Left-Handed Mode in Settings.',
          ),
        ),
        SizedBox(width: 10),
        Expanded(
          child: _InfoCard(
            icon: Icons.sync_rounded,
            accent: GameConfig.neonMagenta,
            title: 'FLIP (TAP)',
            body:
                'Instantly switches your core and entire ring between Cyan and Magenta. 0.6s cooldown. Time your flip right before impact!',
          ),
        ),
        SizedBox(width: 10),
        Expanded(
          child: _InfoCard(
            icon: Icons.scatter_plot_rounded,
            accent: Color(0xFFFFD54F),
            title: 'SHOTGUN (HOLD)',
            body:
                'Hold to expand your ring 2× (-35% move speed). Release to launch all orbs radially outward as fast projectiles, leaving your ring empty.',
          ),
        ),
      ],
    );
  }
}

class _PolarityTab extends StatelessWidget {
  const _PolarityTab();

  @override
  Widget build(BuildContext context) {
    return const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _PolarityCard(
            title: 'SAME COLOR',
            accent: GameConfig.neonCyan,
            items: [
              ('Collect', 'Auto-magnetize matching loose floor orbs (up to 24).'),
              ('Steal', 'Move faster during a ring clash to steal 1 orb (0.35s cooldown).'),
              ('Core Bounce', 'Same-color orbs & shotgun shots knock cores back safely (great for zone shoves!).'),
            ],
          ),
        ),
        SizedBox(width: 10),
        Expanded(
          child: _PolarityCard(
            title: 'OPPOSITE COLOR',
            accent: GameConfig.neonMagenta,
            items: [
              ('Shatter', 'Opposite ring orbs destroy each other 1-for-1 in sparks.'),
              ('Instant KO', 'Hit an opposite-color core with an orb or shotgun shot to pop it!'),
              ('Loose Orbs', 'Opposite floor orbs are gently nudged out of your way.'),
            ],
          ),
        ),
      ],
    );
  }
}

class _MatchRulesTab extends StatelessWidget {
  const _MatchRulesTab();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _RuleTile(
                icon: Icons.timer_rounded,
                accent: GameConfig.neonCyan,
                title: 'WIN CONDITIONS',
                desc:
                    'BR: Last survivor or #1 at 0:00. Survival: Beat your wave & time. 5v5: First to 25 KOs.',
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: _RuleTile(
                icon: Icons.shield_rounded,
                accent: Color(0xFFFFD54F),
                title: 'SPAWN SHIELD',
                desc:
                    '1.5s golden immunity on start & 5v5 respawn. Collect orbs safely—no combat while shielded.',
              ),
            ),
          ],
        ),
        SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _RuleTile(
                icon: Icons.workspace_premium_rounded,
                accent: Color(0xFFFFD54F),
                title: 'CROWNED BOSSES',
                desc:
                    'BR & Survival: Pop giants for 14 orbs & claim the Crown (+15% move speed).',
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: _RuleTile(
                icon: Icons.warning_amber_rounded,
                accent: GameConfig.zoneEdgeColor,
                title: 'DANGER ZONE (BR)',
                desc:
                    'Red circle shrinks all match in Battle Royale: -1 orb/s outside, KO at 0.',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ModesTab extends StatelessWidget {
  const _ModesTab();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Team vs Polarity visual clarification strip.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
              width: 1.1,
            ),
          ),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 14,
            runSpacing: 4,
            children: [
              _LegendPair(
                label: 'TEAMS',
                colorA: TeamSide.gold.color,
                nameA: 'GOLD',
                colorB: TeamSide.emerald.color,
                nameB: 'EMERALD',
              ),
              _LegendPair(
                label: 'POLARITY',
                colorA: GameConfig.neonCyan,
                nameA: 'CYAN',
                colorB: GameConfig.neonMagenta,
                nameB: 'MAGENTA',
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _InfoCard(
                icon: Icons.emoji_events_rounded,
                accent: GameConfig.neonCyan,
                title: 'BATTLE ROYALE',
                body:
                    '16 competitors, 90s shrinking red zone, no respawns. Outlast everyone or hold Rank #1 at 0:00.',
              ),
            ),
            SizedBox(width: 9),
            Expanded(
              child: _InfoCard(
                icon: Icons.local_fire_department_rounded,
                accent: GameConfig.neonMagenta,
                title: 'SURVIVAL',
                body:
                    'Full open arena, no danger zone, one life. Waves escalate every 25s and a Crowned Boss spawns every 45s.',
              ),
            ),
            SizedBox(width: 9),
            Expanded(
              child: _InfoCard(
                icon: Icons.groups_rounded,
                accent: Color(0xFFFFD54F),
                title: '5v5 CLASH',
                body:
                    'Gold vs Emerald teams, 90s clock, 3s respawn with shield. First to 25 KOs (or most at 0:00) wins. No friendly fire.',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LegendPair extends StatelessWidget {
  const _LegendPair({
    required this.label,
    required this.colorA,
    required this.nameA,
    required this.colorB,
    required this.nameB,
  });

  final String label;
  final Color colorA;
  final String nameA;
  final Color colorB;
  final String nameB;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label:',
          style: GoogleFonts.orbitron(
            color: Colors.white60,
            fontSize: 8.8,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.9,
          ),
        ),
        const SizedBox(width: 6),
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: colorA, shape: BoxShape.circle),
        ),
        const SizedBox(width: 3),
        Text(
          nameA,
          style: GoogleFonts.orbitron(
            color: colorA,
            fontSize: 8.8,
            fontWeight: FontWeight.w800,
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 5),
          child: Text(
            'vs',
            style: TextStyle(color: Colors.white54, fontSize: 10),
          ),
        ),
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: colorB, shape: BoxShape.circle),
        ),
        const SizedBox(width: 3),
        Text(
          nameB,
          style: GoogleFonts.orbitron(
            color: colorB,
            fontSize: 8.8,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.orbitron(
                    color: accent,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _PolarityCard extends StatelessWidget {
  const _PolarityCard({
    required this.title,
    required this.accent,
    required this.items,
  });

  final String title;
  final Color accent;
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                title,
                style: GoogleFonts.orbitron(
                  color: accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final item in items) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: RichText(
                text: TextSpan(
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11.2,
                    height: 1.3,
                  ),
                  children: [
                    TextSpan(
                      text: '${item.$1}: ',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextSpan(text: item.$2),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({
    required this.icon,
    required this.accent,
    required this.title,
    required this.desc,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String desc;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.45), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: accent, size: 19),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.orbitron(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  desc,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    height: 1.28,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
