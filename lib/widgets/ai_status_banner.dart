import 'package:flutter/material.dart';

import '../design/app_theme.dart';
import '../design/food_illustration.dart';
import '../design/kitchen_motion.dart';
import '../models/inventory.dart';
import '../services/ai_service.dart';

/// Compact live AI connection badge shown on AI surfaces.
class AiStatusBadge extends StatelessWidget {
  const AiStatusBadge({super.key, required this.status, this.onRefresh});
  final AiConnectionStatus status;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final bool live = status.configured && status.reachable;
    final Color bg = live
        ? FridgeTheme.sageSoft
        : status.configured
        ? FridgeTheme.amberSoft
        : FridgeTheme.ivory;
    final Color fg = live
        ? FridgeTheme.sage
        : status.configured
        ? FridgeTheme.amber
        : FridgeTheme.muted;
    final IconData icon = live
        ? Icons.cloud_done_outlined
        : status.configured
        ? Icons.cloud_sync_outlined
        : Icons.cloud_off_outlined;

    return Container(
      key: const Key('ai-status-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fg.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          if (live)
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Center(
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: Color(0x30215190),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: SizedBox(
                      width: 6.5,
                      height: 6.5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xFF215190),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 15, color: fg),
            ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              status.badgeLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
          if (status.supportsVision && live)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: fg.withValues(alpha: 0.16)),
              ),
              child: Text(
                'Vision',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          if (onRefresh != null)
            IconButton(
              tooltip: 'AI 연결 상태 새로고침',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: Icon(Icons.refresh_rounded, size: 16, color: fg),
              onPressed: onRefresh,
            ),
        ],
      ),
    );
  }
}

/// One-tap rescue card for ingredients expiring within 3 days (D-0..D-3).
class ExpiringRescueCard extends StatelessWidget {
  const ExpiringRescueCard({
    super.key,
    required this.expiringBatches,
    required this.aiConfigured,
    required this.busy,
    this.brief,
    this.error = '',
    required this.onRescue,
  });

  final List<InventoryBatch> expiringBatches;
  final bool aiConfigured;
  final bool busy;
  final ExpiringRescueBrief? brief;
  final String error;
  final VoidCallback onRescue;

  @override
  Widget build(BuildContext context) {
    if (expiringBatches.isEmpty) return const SizedBox.shrink();
    final previewItems = expiringBatches.take(4).toList();
    final dishItems = previewItems.take(3).toList();
    final previewNames = previewItems
        .map((b) {
          final days = b.daysRemaining();
          final tag = days == null
              ? '기한 미상'
              : days < 0
              ? '${-days}일 지남'
              : days == 0
              ? 'D-day'
              : 'D-$days';
          return '${b.name}($tag)';
        })
        .join(' · ');

    return Container(
      key: const Key('expiring-rescue-card'),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFBF5), Color(0xFFFCEAD5)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE9C9A4)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x126B3814),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFBE1C9),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFC0C9D2)),
                  ),
                  child: const Icon(
                    Icons.local_fire_department_rounded,
                    color: FridgeTheme.terracotta,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '오늘의 임박 재료 구출 (${expiringBatches.length}개)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: const Color(0xFF7B3412),
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                SizedBox(
                  width: 36.0 + (dishItems.length - 1) * 24.0,
                  height: 36,
                  child: Stack(
                    children: [
                      for (var i = 0; i < dishItems.length; i++)
                        Positioned(
                          left: i * 24.0,
                          top: 0,
                          child: Container(
                            width: 36,
                            height: 36,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFD8DEE3),
                                width: 1.5,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x166B3814),
                                  blurRadius: 5,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: FoodIllustration(
                              name: dishItems[i].name,
                              category: dishItems[i].category,
                              artKey: dishItems[i].artKey,
                              photoFile: dishItems[i].photoFile,
                              size: 24,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    previewNames,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF5A4331),
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            if (brief != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFD8DDE2)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      brief!.summary,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: FridgeTheme.ink,
                      ),
                    ),
                    if (brief!.storageTips.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final tip in brief!.storageTips)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• ${tip.item}: ${tip.tip}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF4F463D),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
            if (error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                error,
                style: const TextStyle(
                  fontSize: 12,
                  color: FridgeTheme.terracotta,
                ),
              ),
            ],
            const SizedBox(height: 14),
            TactilePress(
              enabled: !busy,
              scaleDown: 0.98,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: busy
                        ? const [Color(0xFFE3C8BE), Color(0xFFD5B7AC)]
                        : const [
                            Color(0xFFC44D26),
                            FridgeTheme.terracotta,
                            Color(0xFF993515),
                          ],
                  ),
                  boxShadow: busy
                      ? null
                      : const [
                          BoxShadow(
                            color: Color(0x28993515),
                            blurRadius: 12,
                            offset: Offset(0, 5),
                          ),
                        ],
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('expiring-rescue-button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.transparent,
                      disabledBackgroundColor: Colors.transparent,
                      foregroundColor: Colors.white,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: busy ? null : onRescue,
                    icon: const Icon(Icons.auto_awesome, size: 18),
                    label: Text(
                      aiConfigured
                          ? '임박 재료 한 끼 구출 · 보관 팁 받기'
                          : '임박 재료 선택해서 요리 준비하기',
                    ),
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
