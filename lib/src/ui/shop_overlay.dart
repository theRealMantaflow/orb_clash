import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';
import '../services/storage_service.dart';
import 'skin_preview.dart';

/// Landscape Shop overlay with two tabs:
/// - **Upgrades**: 3 permanent 5-tier upgrades (Starting Orbs, Spin Speed, Magnet)
/// - **Skins**: 6 procedural core skins with live previews and Buy/Equip states
class ShopOverlay extends StatefulWidget {
  const ShopOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  State<ShopOverlay> createState() => _ShopOverlayState();
}

class _ShopOverlayState extends State<ShopOverlay> {
  late int _tab = widget.game.shopTabNotifier.value;

  @override
  void initState() {
    super.initState();
    widget.game.shopTabNotifier.addListener(_syncTab);
  }

  void _syncTab() {
    if (!mounted) return;
    final next = widget.game.shopTabNotifier.value;
    if (next != _tab) {
      setState(() => _tab = next);
    }
  }

  @override
  void dispose() {
    widget.game.shopTabNotifier.removeListener(_syncTab);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final storage = game.storage;

    return ListenableBuilder(
      listenable: storage,
      builder: (context, _) {
        return NeonModalShell(
          title: _tab == 0 ? 'UPGRADES' : 'CORE SKINS',
          icon: _tab == 0 ? Icons.upgrade_rounded : Icons.palette_rounded,
          accent: _tab == 0 ? GameConfig.neonCyan : GameConfig.neonMagenta,
          maxWidth: 660,
          maxHeight: 332,
          headerTrailing: CoinBadge(coins: storage.coins, compact: true),
          onClose: game.closeShop,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              children: [
                // Tab selector
                Row(
                  children: [
                    _ShopTabButton(
                      label: 'UPGRADES',
                      icon: Icons.upgrade_rounded,
                      accent: GameConfig.neonCyan,
                      selected: _tab == 0,
                      onTap: () {
                        game.playUiTap();
                        game.shopTabNotifier.value = 0;
                      },
                    ),
                    const SizedBox(width: 10),
                    _ShopTabButton(
                      label: 'SKINS (${storage.unlockedSkins.length}/${kCoreSkins.length})',
                      icon: Icons.palette_rounded,
                      accent: GameConfig.neonMagenta,
                      selected: _tab == 1,
                      onTap: () {
                        game.playUiTap();
                        game.shopTabNotifier.value = 1;
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: _tab == 0
                      ? _UpgradesTab(storage: storage, onTapSound: game.playUiTap)
                      : _SkinsTab(storage: storage, onTapSound: game.playUiTap),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  OrbitClashGame get game => widget.game;
}

class _ShopTabButton extends StatelessWidget {
  const _ShopTabButton({
    required this.label,
    required this.icon,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color accent;
  final bool selected;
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
                Icon(icon, size: 15, color: selected ? accent : Colors.white54),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: GoogleFonts.orbitron(
                    color: selected ? Colors.white : Colors.white60,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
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

class _UpgradesTab extends StatelessWidget {
  const _UpgradesTab({required this.storage, required this.onTapSound});

  final StorageService storage;
  final VoidCallback onTapSound;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _UpgradeCard(
              type: UpgradeType.startingOrbs,
              storage: storage,
              onTapSound: onTapSound,
              icon: Icons.scatter_plot_rounded,
              title: 'STARTING ORBS',
              accent: GameConfig.neonCyan,
              valueFormatter: (lvl) => '${GameConfig.startingOrbsTiers[lvl]} orbs',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _UpgradeCard(
              type: UpgradeType.spinSpeed,
              storage: storage,
              onTapSound: onTapSound,
              icon: Icons.rotate_right_rounded,
              title: 'RING SPIN SPEED',
              accent: GameConfig.neonMagenta,
              valueFormatter: (lvl) =>
                  '${GameConfig.spinSpeedTiers[lvl].toStringAsFixed(2)}x',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _UpgradeCard(
              type: UpgradeType.magnetRadius,
              storage: storage,
              onTapSound: onTapSound,
              icon: Icons.track_changes_rounded,
              title: 'MAGNET RADIUS',
              accent: const Color(0xFFFFD54F),
              valueFormatter: (lvl) =>
                  '${GameConfig.magnetRadiusTiers[lvl].toStringAsFixed(2)}x',
            ),
          ),
        ],
      ),
    );
  }
}

class _UpgradeCard extends StatelessWidget {
  const _UpgradeCard({
    required this.type,
    required this.storage,
    required this.onTapSound,
    required this.icon,
    required this.title,
    required this.accent,
    required this.valueFormatter,
  });

  final UpgradeType type;
  final StorageService storage;
  final VoidCallback onTapSound;
  final IconData icon;
  final String title;
  final Color accent;
  final String Function(int level) valueFormatter;

  @override
  Widget build(BuildContext context) {
    final int level = storage.upgradeLevel(type);
    final int? nextCost = storage.upgradeCost(type);
    final bool isMaxed = nextCost == null;
    final bool canAfford = !isMaxed && storage.coins >= nextCost;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: accent.withValues(alpha: isMaxed ? 0.85 : 0.45),
          width: 1.4,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.16),
              border: Border.all(color: accent, width: 1.4),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 8),
          // 5 level pips (tier 1..5).
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(5, (i) {
              final bool filled = i <= level;
              return Container(
                width: 16,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: filled ? accent : Colors.white12,
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
          const SizedBox(height: 8),
          Text(
            isMaxed
                ? '${valueFormatter(level)}  (MAX)'
                : '${valueFormatter(level)}  →  ${valueFormatter(level + 1)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: isMaxed ? accent : Colors.white.withValues(alpha: 0.9),
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 36,
            child: ElevatedButton(
              onPressed: canAfford
                  ? () {
                      onTapSound();
                      storage.purchaseUpgrade(type);
                    }
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: isMaxed
                    ? Colors.white12
                    : (canAfford ? accent : Colors.white12),
                foregroundColor: isMaxed
                    ? Colors.white70
                    : (canAfford ? GameConfig.voidColor : Colors.white38),
                disabledBackgroundColor: Colors.white10,
                disabledForegroundColor:
                    isMaxed ? accent.withValues(alpha: 0.9) : Colors.white38,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                elevation: 0,
              ),
              child: isMaxed
                  ? Text(
                      'MAXED',
                      style: GoogleFonts.orbitron(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.monetization_on_rounded,
                          size: 14,
                          color: canAfford
                              ? GameConfig.voidColor
                              : const Color(0x88FFD54F),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '$nextCost',
                          style: GoogleFonts.orbitron(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SkinsTab extends StatelessWidget {
  const _SkinsTab({required this.storage, required this.onTapSound});

  final StorageService storage;
  final VoidCallback onTapSound;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      itemCount: kCoreSkins.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
        childAspectRatio: 1.82,
      ),
      itemBuilder: (context, index) {
        final skin = kCoreSkins[index];
        final bool unlocked = storage.isSkinUnlocked(skin.id);
        final bool equipped = storage.equippedSkin == skin.id;
        final bool canAfford = !unlocked && storage.coins >= skin.price;

        final Color borderColor = equipped
            ? GameConfig.neonCyan
            : (unlocked
                  ? Colors.white24
                  : (canAfford
                        ? const Color(0xFFFFD54F).withValues(alpha: 0.75)
                        : Colors.white12));

        return Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: equipped
                ? GameConfig.neonCyan.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: equipped ? 1.8 : 1.1,
            ),
          ),
          child: Row(
            children: [
              SkinPreview(
                skinId: skin.id,
                size: 56,
                showRing: false,
                animate: equipped,
                polarity: index.isEven ? Polarity.cyan : Polarity.magenta,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.orbitron(
                        color: Colors.white,
                        fontSize: 9.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      skin.tagline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 9.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      height: 26,
                      child: ElevatedButton(
                        onPressed: equipped
                            ? null
                            : (unlocked
                                  ? () {
                                      onTapSound();
                                      storage.equipSkin(skin.id);
                                    }
                                  : (canAfford
                                        ? () {
                                            onTapSound();
                                            storage.purchaseSkin(skin.id);
                                          }
                                        : null)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: equipped
                              ? GameConfig.neonCyan.withValues(alpha: 0.2)
                              : (unlocked
                                    ? GameConfig.neonCyan
                                    : (canAfford
                                          ? const Color(0xFFFFD54F)
                                          : Colors.white12)),
                          foregroundColor: equipped
                              ? GameConfig.neonCyan
                              : GameConfig.voidColor,
                          disabledBackgroundColor: equipped
                              ? GameConfig.neonCyan.withValues(alpha: 0.22)
                              : Colors.white10,
                          disabledForegroundColor: equipped
                              ? GameConfig.neonCyan
                              : Colors.white38,
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          elevation: 0,
                        ),
                        child: equipped
                            ? Text(
                                'EQUIPPED',
                                style: GoogleFonts.orbitron(
                                  fontSize: 8.2,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                ),
                              )
                            : (unlocked
                                  ? Text(
                                      'EQUIP',
                                      style: GoogleFonts.orbitron(
                                        fontSize: 8.5,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.8,
                                      ),
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.monetization_on_rounded,
                                          size: 12,
                                          color: canAfford
                                              ? GameConfig.voidColor
                                              : const Color(0x88FFD54F),
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          '${skin.price}',
                                          style: GoogleFonts.orbitron(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ],
                                    )),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Clean Store placeholder overlay ready for Milestone 6 (Ad-Free & Bundles).
class StoreOverlay extends StatelessWidget {
  const StoreOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    return NeonModalShell(
      title: 'STORE',
      icon: Icons.storefront_rounded,
      accent: const Color(0xFFFFD54F),
      maxWidth: 460,
      maxHeight: 260,
      headerTrailing: CoinBadge(coins: game.storage.coins, compact: true),
      onClose: game.closeStore,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0x26FFD54F),
                border: Border.all(
                  color: const Color(0xFFFFD54F),
                  width: 1.6,
                ),
              ),
              child: const Icon(
                Icons.workspace_premium_rounded,
                color: Color(0xFFFFD54F),
                size: 28,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'AD-FREE & BUNDLES COMING SOON',
              textAlign: TextAlign.center,
              style: GoogleFonts.orbitron(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Earn coins from matches to unlock permanent upgrades and procedural core skins today!',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white60,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 36,
              child: ElevatedButton(
                onPressed: game.closeStore,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFFD54F),
                  foregroundColor: GameConfig.voidColor,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  elevation: 0,
                ),
                child: Text(
                  'GOT IT',
                  style: GoogleFonts.orbitron(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
