import 'package:flutter/material.dart';

import '../design/app_theme.dart';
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
        ? const Color(0xFFE4F1E0)
        : status.configured
        ? const Color(0xFFF6ECDD)
        : const Color(0xFFECEFE9);
    final Color fg = live
        ? const Color(0xFF215A32)
        : status.configured
        ? const Color(0xFF8C5319)
        : FridgeTheme.muted;
    final IconData icon = live
        ? Icons.cloud_done_outlined
        : status.configured
        ? Icons.cloud_sync_outlined
        : Icons.cloud_off_outlined;

    return Container(
      key: const Key('ai-status-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: fg.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              status.badgeLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
          if (status.supportsVision && live)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(999),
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
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: Icon(Icons.refresh, size: 16, color: fg),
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
    final previewNames = expiringBatches.take(4).map((b) {
      final days = b.daysRemaining();
      final tag = days == 0 ? 'D-day' : 'D-$days';
      return '${b.name}($tag)';
    }).join(' · ');

    return Card(
      key: const Key('expiring-rescue-card'),
      color: const Color(0xFFFFF8EE),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE7CFAF)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.local_fire_department_outlined,
                  color: Color(0xFFB3541E),
                  size: 20,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '오늘의 임박 재료 구출 (${expiringBatches.length}개)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: const Color(0xFF7B3412),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              previewNames,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF5A4331),
                fontWeight: FontWeight.w500,
              ),
            ),
            if (brief != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      brief!.summary,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    if (brief!.storageTips.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final tip in brief!.storageTips)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '• ${tip.item}: ${tip.tip}',
                            style: const TextStyle(fontSize: 12),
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
                style: const TextStyle(fontSize: 12, color: Color(0xFF97572D)),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('expiring-rescue-button'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFB3541E),
                  foregroundColor: Colors.white,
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
          ],
        ),
      ),
    );
  }
}
