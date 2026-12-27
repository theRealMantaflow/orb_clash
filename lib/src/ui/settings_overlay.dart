import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';
import '../services/cloud_sync_service.dart';
import 'skin_preview.dart';

/// Compact landscape Settings overlay with editable Player Name, gameplay
/// toggles (SFX, Screen Shake, Haptics, Left-Handed Mode), and 2-step Reset.
class SettingsOverlay extends StatefulWidget {
  const SettingsOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  State<SettingsOverlay> createState() => _SettingsOverlayState();
}

class _SettingsOverlayState extends State<SettingsOverlay> {
  late final TextEditingController _nameController;
  bool _confirmingReset = false;
  bool _justReset = false;
  bool _confirmingDeleteCloud = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.game.storage.playerName,
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    widget.game.playUiTap();
    await widget.game.storage.setPlayerName(_nameController.text);
    if (!mounted) return;
    final sanitized = widget.game.storage.playerName;
    if (_nameController.text != sanitized) {
      _nameController.text = sanitized;
    }
    FocusScope.of(context).unfocus();
  }

  Future<void> _handleResetTap() async {
    widget.game.playUiTap();
    if (!_confirmingReset) {
      setState(() {
        _confirmingReset = true;
        _justReset = false;
      });
      return;
    }
    await widget.game.storage.resetProgress();
    if (!mounted) return;
    setState(() {
      _confirmingReset = false;
      _justReset = true;
    });
  }

  Future<void> _handleDeleteCloudTap() async {
    final cloud = widget.game.cloudSync;
    if (cloud == null || !cloud.isSignedIn || cloud.isSyncing) return;
    widget.game.playUiTap();
    if (!_confirmingDeleteCloud) {
      setState(() => _confirmingDeleteCloud = true);
      return;
    }
    await cloud.deleteCloudAccount();
    if (!mounted) return;
    setState(() => _confirmingDeleteCloud = false);
  }

  @override
  Widget build(BuildContext context) {
    final storage = widget.game.storage;
    final cloud = widget.game.cloudSync;
    final Listenable listenable = cloud != null
        ? Listenable.merge([storage, cloud])
        : storage;

    return NeonModalShell(
      title: 'SETTINGS',
      icon: Icons.settings_rounded,
      accent: GameConfig.neonCyan,
      maxWidth: 620,
      maxHeight: 326,
      onClose: () {
        _saveName();
        widget.game.closeSettings();
      },
      child: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) {
          final difficulty = botDifficultyByLevel(storage.botDifficulty);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Left column: Player Name + Bot Difficulty + Reset Progress
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'PLAYER NAME',
                        style: GoogleFonts.orbitron(
                          color: GameConfig.neonCyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _nameController,
                              maxLength: GameConfig.maxPlayerNameLength,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _saveName(),
                              style: GoogleFonts.orbitron(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              decoration: InputDecoration(
                                counterText: '',
                                isDense: true,
                                filled: true,
                                fillColor: Colors.white.withValues(alpha: 0.06),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: GameConfig.neonCyan
                                        .withValues(alpha: 0.45),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.22),
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: GameConfig.neonCyan,
                                    width: 1.6,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 36,
                            child: ElevatedButton(
                              onPressed: _saveName,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: GameConfig.neonCyan,
                                foregroundColor: GameConfig.voidColor,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                elevation: 0,
                              ),
                              child: Text(
                                'SAVE',
                                style: GoogleFonts.orbitron(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: difficulty.color.withValues(alpha: 0.55),
                            width: 1.2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'BOT DIFFICULTY',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.orbitron(
                                      color: Colors.white,
                                      fontSize: 9.2,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.9,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        difficulty.color.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: difficulty.color,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Text(
                                    difficulty.label,
                                    style: GoogleFonts.orbitron(
                                      color: difficulty.color,
                                      fontSize: 8.2,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 24,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3.5,
                                  activeTrackColor: difficulty.color,
                                  inactiveTrackColor: Colors.white12,
                                  thumbColor: difficulty.color,
                                  overlayColor:
                                      difficulty.color.withValues(alpha: 0.2),
                                  activeTickMarkColor:
                                      GameConfig.voidColor.withValues(alpha: 0.7),
                                  inactiveTickMarkColor: Colors.white30,
                                  tickMarkShape: const RoundSliderTickMarkShape(
                                    tickMarkRadius: 1.8,
                                  ),
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6.5,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 11,
                                  ),
                                ),
                                child: Slider(
                                  value: storage.botDifficulty.toDouble(),
                                  min: 0,
                                  max: 4,
                                  divisions: 4,
                                  onChanged: (val) {
                                    final int next = val.round();
                                    if (next != storage.botDifficulty) {
                                      widget.game.playUiTap();
                                      storage.setBotDifficulty(next);
                                    }
                                  },
                                ),
                              ),
                            ),
                            Text(
                              difficulty.description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 9.8,
                                height: 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 9),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: GameConfig.zoneEdgeColor
                              .withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: GameConfig.zoneEdgeColor
                                .withValues(alpha: _confirmingReset ? 0.9 : 0.4),
                            width: 1.2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _confirmingReset
                                  ? 'TAP AGAIN TO CONFIRM RESET'
                                  : (_justReset
                                        ? 'PROGRESS RESET'
                                        : 'RESET PROGRESS'),
                              style: GoogleFonts.orbitron(
                                color: _confirmingReset
                                    ? GameConfig.zoneEdgeColor
                                    : (_justReset
                                          ? GameConfig.neonCyan
                                          : Colors.white70),
                                fontSize: 9.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.85,
                              ),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Clears coins, stats, upgrades, and skins. Keeps your settings.',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 9.8,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: SizedBox(
                                    height: 30,
                                    child: OutlinedButton(
                                      onPressed: _handleResetTap,
                                      style: OutlinedButton.styleFrom(
                                        backgroundColor: _confirmingReset
                                            ? GameConfig.zoneEdgeColor
                                            : Colors.transparent,
                                        foregroundColor: _confirmingReset
                                            ? Colors.white
                                            : GameConfig.zoneEdgeColor,
                                        side: const BorderSide(
                                          color: GameConfig.zoneEdgeColor,
                                          width: 1.3,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(9),
                                        ),
                                        padding: EdgeInsets.zero,
                                      ),
                                      child: Text(
                                        _confirmingReset
                                            ? 'CONFIRM RESET'
                                            : 'RESET',
                                        style: GoogleFonts.orbitron(
                                          fontSize: 9.2,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.9,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (_confirmingReset) ...[
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    height: 30,
                                    child: TextButton(
                                      onPressed: () {
                                        widget.game.playUiTap();
                                        setState(() => _confirmingReset = false);
                                      },
                                      child: Text(
                                        'CANCEL',
                                        style: GoogleFonts.orbitron(
                                          color: Colors.white70,
                                          fontSize: 9.2,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 16),

                // Right column: 5 switches + Cloud Save card
                Expanded(
                  flex: 6,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SettingSwitchRow(
                        icon: Icons.music_note_rounded,
                        label: 'Background Music',
                        subtitle: 'Dynamic neon tracks per mode',
                        value: storage.musicEnabled,
                        accent: GameConfig.neonMagenta,
                        onChanged: (v) {
                          storage.setMusicEnabled(v);
                          widget.game.playUiTap();
                        },
                      ),
                      const SizedBox(height: 5),
                      _SettingSwitchRow(
                        icon: Icons.volume_up_rounded,
                        label: 'Sound Effects',
                        subtitle: 'Synthesized retro arcade audio',
                        value: storage.sfxEnabled,
                        accent: GameConfig.neonCyan,
                        onChanged: (v) {
                          storage.setSfxEnabled(v);
                          if (v) widget.game.audio.playUiTap();
                        },
                      ),
                      const SizedBox(height: 5),
                      _SettingSwitchRow(
                        icon: Icons.vibration_rounded,
                        label: 'Screen Shake',
                        subtitle: 'Impact camera punch',
                        value: storage.screenShakeEnabled,
                        accent: GameConfig.neonCyan,
                        onChanged: (v) {
                          widget.game.playUiTap();
                          storage.setScreenShakeEnabled(v);
                        },
                      ),
                      const SizedBox(height: 5),
                      _SettingSwitchRow(
                        icon: Icons.touch_app_rounded,
                        label: 'Haptic Feedback',
                        subtitle:
                            'Multi-intensity haptics on flips, clashes & KOs',
                        value: storage.hapticsEnabled,
                        accent: GameConfig.neonMagenta,
                        onChanged: (v) {
                          storage.setHapticsEnabled(v);
                          if (v) widget.game.playUiTap();
                        },
                      ),
                      const SizedBox(height: 5),
                      _SettingSwitchRow(
                        icon: Icons.swap_horiz_rounded,
                        label: 'Left-Handed Controls',
                        subtitle: 'Joystick right • Buttons left',
                        value: storage.leftHandedMode,
                        accent: const Color(0xFFFFD54F),
                        onChanged: (v) {
                          widget.game.playUiTap();
                          storage.setLeftHandedMode(v);
                        },
                      ),
                      if (cloud != null) ...[
                        const SizedBox(height: 6),
                        _CloudSaveCard(
                          cloud: cloud,
                          confirmingDelete: _confirmingDeleteCloud,
                          onSignIn: () {
                            widget.game.playUiTap();
                            cloud.signInWithGoogle();
                          },
                          onSyncNow: () {
                            widget.game.playUiTap();
                            cloud.syncNow(immediate: true);
                          },
                          onSignOut: () {
                            widget.game.playUiTap();
                            setState(() => _confirmingDeleteCloud = false);
                            cloud.signOut();
                          },
                          onDeleteTap: _handleDeleteCloudTap,
                          onCancelDelete: () {
                            widget.game.playUiTap();
                            setState(() => _confirmingDeleteCloud = false);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.value,
    required this.accent,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final bool value;
  final Color accent;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: value ? accent.withValues(alpha: 0.45) : Colors.white12,
          width: 1.1,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: value ? accent : Colors.white38, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.85,
            child: Switch(
              value: value,
              activeThumbColor: accent,
              activeTrackColor: accent.withValues(alpha: 0.35),
              inactiveThumbColor: Colors.white54,
              inactiveTrackColor: Colors.white12,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _CloudSaveCard extends StatelessWidget {
  const _CloudSaveCard({
    required this.cloud,
    required this.confirmingDelete,
    required this.onSignIn,
    required this.onSyncNow,
    required this.onSignOut,
    required this.onDeleteTap,
    required this.onCancelDelete,
  });

  final CloudSyncService cloud;
  final bool confirmingDelete;
  final VoidCallback onSignIn;
  final VoidCallback onSyncNow;
  final VoidCallback onSignOut;
  final VoidCallback onDeleteTap;
  final VoidCallback onCancelDelete;

  @override
  Widget build(BuildContext context) {
    final bool signedIn = cloud.isSignedIn;
    final bool available = cloud.isAvailable;
    final bool syncing = cloud.isSyncing;
    final String? error = cloud.lastSyncError;

    final Color borderAccent = !available
        ? Colors.white24
        : (error != null
              ? const Color(0xFFFFB74D)
              : (signedIn ? GameConfig.neonCyan : Colors.white24));

    final String badgeText = syncing
        ? 'SYNCING...'
        : (!available
              ? 'OFFLINE'
              : (error != null
                    ? 'RETRY'
                    : (signedIn
                          ? (cloud.hasSynced ? 'SYNCED' : 'LINKED')
                          : 'GUEST')));

    final Color badgeColor = syncing
        ? GameConfig.neonCyan
        : (!available
              ? Colors.white54
              : (error != null
                    ? const Color(0xFFFFB74D)
                    : (signedIn ? const Color(0xFF00E676) : Colors.white54)));

    final String accountLabel =
        (cloud.userEmail != null && cloud.userEmail!.isNotEmpty)
        ? cloud.userEmail!
        : ((cloud.userDisplayName != null && cloud.userDisplayName!.isNotEmpty)
              ? cloud.userDisplayName!
              : 'Google Account');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: borderAccent.withValues(alpha: signedIn ? 0.55 : 0.45),
          width: 1.1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                signedIn
                    ? Icons.cloud_done_rounded
                    : (available
                          ? Icons.cloud_outlined
                          : Icons.cloud_off_rounded),
                color: badgeColor,
                size: 15,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'CLOUD SAVE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.orbitron(
                    color: Colors.white,
                    fontSize: 9.0,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: badgeColor.withValues(alpha: 0.7),
                    width: 0.9,
                  ),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.orbitron(
                    color: badgeColor,
                    fontSize: 7.4,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (!signedIn) ...[
            Text(
              error ?? 'Back up coins, upgrades & skins',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: error != null ? const Color(0xFFFFB74D) : Colors.white54,
                fontSize: 9.6,
              ),
            ),
            const SizedBox(height: 5),
            SizedBox(
              height: 28,
              child: ElevatedButton.icon(
                onPressed: (available && !syncing) ? onSignIn : null,
                icon: syncing
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: GameConfig.voidColor,
                        ),
                      )
                    : const Icon(Icons.login_rounded, size: 13),
                label: Text(
                  available ? 'Sign in with Google' : 'Cloud Unavailable',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.orbitron(
                    fontSize: 8.4,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: GameConfig.neonCyan,
                  foregroundColor: GameConfig.voidColor,
                  disabledBackgroundColor: Colors.white12,
                  disabledForegroundColor: Colors.white38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  elevation: 0,
                ),
              ),
            ),
          ] else ...[
            Text(
              error ?? accountLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: error != null ? const Color(0xFFFFB74D) : Colors.white70,
                fontSize: 9.6,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 26,
                    child: OutlinedButton(
                      onPressed: syncing ? null : onSyncNow,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: GameConfig.neonCyan,
                        side: BorderSide(
                          color: GameConfig.neonCyan
                              .withValues(alpha: syncing ? 0.35 : 0.8),
                          width: 1.1,
                        ),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        syncing ? 'SYNCING' : 'SYNC',
                        style: GoogleFonts.orbitron(
                          fontSize: 8.2,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: 26,
                    child: OutlinedButton(
                      onPressed: syncing ? null : onSignOut,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(
                          color: Colors.white24,
                          width: 1.1,
                        ),
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        'SIGN OUT',
                        style: GoogleFonts.orbitron(
                          fontSize: 8.2,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (confirmingDelete) ...[
                  GestureDetector(
                    onTap: onCancelDelete,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        'CANCEL',
                        style: GoogleFonts.orbitron(
                          color: Colors.white60,
                          fontSize: 7.4,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                GestureDetector(
                  onTap: syncing ? null : onDeleteTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      confirmingDelete
                          ? 'CONFIRM DELETE CLOUD DATA'
                          : 'DELETE CLOUD DATA',
                      style: GoogleFonts.orbitron(
                        color: GameConfig.zoneEdgeColor
                            .withValues(alpha: syncing ? 0.4 : 0.92),
                        fontSize: 7.4,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
