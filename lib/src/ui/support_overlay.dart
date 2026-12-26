import 'package:flutter/foundation.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';
import '../services/support_service.dart';
import 'skin_preview.dart';

/// Landscape "Support the Developer" modal backed by Google Play Billing.
/// Strictly fits 720x360dp with zero BackdropFilter, blur, or overflow.
class SupportOverlay extends StatelessWidget {
  const SupportOverlay({super.key, required this.game});

  final OrbitClashGame game;

  static const Color _roseAccent = Color(0xFFFF5E8E);
  static const Color _goldAccent = Color(0xFFFFD54F);

  @override
  Widget build(BuildContext context) {
    final storage = game.storage;
    final support = game.supportService;
    final Listenable listenable = support != null
        ? Listenable.merge([storage, support])
        : storage;

    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final bool isSupporter = storage.isSupporter;
        final bool isPending = support?.isPurchasePending ?? false;
        final String? status = support?.statusMessage;

        return NeonModalShell(
          title: 'SUPPORT THE DEV',
          icon: Icons.favorite_rounded,
          accent: isSupporter ? _goldAccent : _roseAccent,
          maxWidth: 660,
          maxHeight: 332,
          headerTrailing: isSupporter
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: _goldAccent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _goldAccent.withValues(alpha: 0.85),
                      width: 1.2,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.favorite_rounded,
                        color: _roseAccent,
                        size: 13,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'SUPPORTER',
                        style: GoogleFonts.orbitron(
                          color: _goldAccent,
                          fontSize: 9.0,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ],
                  ),
                )
              : null,
          onClose: game.closeSupport,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
            child: Column(
              children: [
                // Compact 2-line indie note
                const Text(
                  'Orbit Clash is built by a solo indie developer. Any one-time tip permanently removes forced ads between matches and unlocks the Supporter badge. Optional rewarded ads (Revive & 2× Coins) stay available.',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 10.6,
                    height: 1.28,
                  ),
                ),
                const SizedBox(height: 10),
                // 3 horizontal tier cards side-by-side
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < kSupportTiers.length; i++) ...[
                        if (i > 0) const SizedBox(width: 10),
                        Expanded(
                          child: _SupportTierCard(
                            tier: kSupportTiers[i],
                            priceLabel:
                                support?.priceLabelFor(
                                  kSupportTiers[i].productId,
                                ) ??
                                kSupportTiers[i].fallbackPrice,
                            owned:
                                support?.isTierOwned(
                                  kSupportTiers[i].productId,
                                ) ??
                                storage.supporterTiers.contains(
                                  kSupportTiers[i].productId,
                                ),
                            pending: isPending,
                            onBuy: () {
                              game.playUiTap();
                              support?.buyTier(kSupportTiers[i].productId);
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 9),
                // Compact footer row: Restore + status + kDebugMode test toggle
                Row(
                  children: [
                    _FooterChipButton(
                      icon: Icons.restore_rounded,
                      label: 'RESTORE PURCHASES',
                      accent: Colors.white70,
                      onTap: isPending
                          ? null
                          : () {
                              game.playUiTap();
                              support?.restorePurchases();
                            },
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        status ?? 'One-time tip • No subscriptions',
                        textAlign: kDebugMode ? TextAlign.center : TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: status != null
                              ? _goldAccent.withValues(alpha: 0.95)
                              : Colors.white54,
                          fontSize: 9.8,
                          fontWeight: status != null
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (kDebugMode) ...[
                      const SizedBox(width: 10),
                      _FooterChipButton(
                        icon: isSupporter
                            ? Icons.bug_report_rounded
                            : Icons.science_rounded,
                        label: isSupporter
                            ? 'DEBUG: CLEAR'
                            : 'DEBUG: TEST SUPPORTER',
                        accent: isSupporter ? _roseAccent : GameConfig.neonCyan,
                        onTap: () {
                          game.playUiTap();
                          support?.debugToggleSupporter();
                        },
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SupportTierCard extends StatelessWidget {
  const _SupportTierCard({
    required this.tier,
    required this.priceLabel,
    required this.owned,
    required this.pending,
    required this.onBuy,
  });

  final SupportTierDef tier;
  final String priceLabel;
  final bool owned;
  final bool pending;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    final Color accent = tier.accent;
    final bool highlight = tier.isHighlighted;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: highlight
            ? accent.withValues(alpha: 0.08)
            : Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: owned
              ? const Color(0xFFFFD54F).withValues(alpha: 0.92)
              : accent.withValues(alpha: highlight ? 0.90 : 0.48),
          width: (highlight || owned) ? 1.8 : 1.2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top row: compact highlight tag or balanced spacer
          SizedBox(
            height: 15,
            child: highlight
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'POPULAR',
                      style: GoogleFonts.orbitron(
                        color: accent,
                        fontSize: 7.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          // Icon badge
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: accent.withValues(alpha: 0.16),
              border: Border.all(color: accent, width: 1.5),
            ),
            child: Icon(tier.icon, color: accent, size: 20),
          ),
          // Title
          Text(
            tier.title.toUpperCase(),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: Colors.white,
              fontSize: 10.0,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
          // Localized price
          Text(
            priceLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: owned ? const Color(0xFFFFD54F) : accent,
              fontSize: 15.0,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
            ),
          ),
          // Action button
          SizedBox(
            width: double.infinity,
            height: 32,
            child: ElevatedButton(
              onPressed: (owned || pending) ? null : onBuy,
              style: ElevatedButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: GameConfig.voidColor,
                disabledBackgroundColor: owned
                    ? const Color(0xFFFFD54F).withValues(alpha: 0.16)
                    : Colors.white10,
                disabledForegroundColor: owned
                    ? const Color(0xFFFFD54F)
                    : Colors.white38,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: owned
                      ? const BorderSide(
                          color: Color(0xFFFFD54F),
                          width: 1.1,
                        )
                      : BorderSide.none,
                ),
                elevation: 0,
              ),
              child: owned
                  ? Text(
                      'OWNED ♥',
                      style: GoogleFonts.orbitron(
                        fontSize: 9.2,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.9,
                      ),
                    )
                  : pending
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white54,
                      ),
                    )
                  : Text(
                      'SUPPORT',
                      style: GoogleFonts.orbitron(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FooterChipButton extends StatelessWidget {
  const _FooterChipButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: enabled
                ? accent.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: enabled
                  ? accent.withValues(alpha: 0.60)
                  : Colors.white24,
              width: 1.1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: enabled ? accent : Colors.white38,
                size: 13,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: GoogleFonts.orbitron(
                  color: enabled ? Colors.white.withValues(alpha: 0.9) : Colors.white38,
                  fontSize: 8.2,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
