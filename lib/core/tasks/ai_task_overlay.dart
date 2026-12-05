import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../router/app_router.dart';
import '../theme/design_tokens.dart';
import 'ai_task_center.dart';

/// 全局悬浮「后台 AI 任务」状态胶囊 + 任务中心弹窗：
/// - 无任务时严格返回原 `child`（0 额外节点、不影响现有页面与测试）；
/// - 存在运行中或近期完成任务时显示紧凑浮窗，允许用户在 AI 编写/规划/扫描期间自由返回书架或浏览他处。
class AiTaskOverlay extends ConsumerWidget {
  const AiTaskOverlay({super.key, required this.child});

  final Widget child;

  void _openCenter(BuildContext context) {
    final navContext =
        appRouterNavigatorKey.currentContext ?? context;
    showDialog<void>(
      context: navContext,
      builder: (_) => const _AiTaskCenterDialog(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(aiTaskCenterProvider);
    if (tasks.isEmpty) return child;

    final running = tasks.where((t) => t.isRunning).toList();
    final failed = tasks.where((t) => t.status == AiTaskStatus.failed).toList();
    final latest = running.isNotEmpty
        ? running.last
        : (failed.isNotEmpty ? failed.last : tasks.last);

    final cs = Theme.of(context).colorScheme;
    final mq = MediaQuery.of(context);
    final isDesktop = mq.size.width >= AppTokens.desktopBreakpoint;
    final bottomOffset =
        mq.padding.bottom + mq.viewInsets.bottom + (isDesktop ? 16.0 : 70.0);

    final IconData leadingIcon;
    final Color accentColor;
    final String summary;
    if (running.isNotEmpty) {
      leadingIcon = Icons.sync_rounded;
      accentColor = cs.primary;
      final extra = running.length > 1 ? ' 等 ${running.length} 项' : '';
      summary = '后台运行$extra：${latest.title} · ${latest.detail}';
    } else if (failed.isNotEmpty) {
      leadingIcon = Icons.error_outline_rounded;
      accentColor = cs.error;
      summary = '后台任务失败：${latest.title}';
    } else {
      leadingIcon = Icons.check_circle_outline_rounded;
      accentColor = Colors.green;
      summary = '后台任务完成：${latest.title}';
    }

    return Stack(
      children: [
        child,
        Positioned(
          right: isDesktop ? 16 : 12,
          left: isDesktop ? null : 12,
          bottom: bottomOffset,
          child: Align(
            alignment:
                isDesktop ? Alignment.bottomRight : Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Material(
                elevation: 4,
                shadowColor: Colors.black26,
                borderRadius: BorderRadius.circular(24),
                color: cs.surfaceContainerHigh,
                surfaceTintColor: accentColor,
                child: InkWell(
                  borderRadius: BorderRadius.circular(24),
                  onTap: () => _openCenter(context),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (running.isNotEmpty)
                          SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accentColor,
                              value: latest.progress,
                            ),
                          )
                        else
                          Icon(leadingIcon, size: 17, color: accentColor),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurface,
                                ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (running.isEmpty)
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => ref
                                .read(aiTaskCenterProvider.notifier)
                                .clearFinished(),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          Icon(
                            Icons.open_in_new_rounded,
                            size: 15,
                            color: cs.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AiTaskCenterDialog extends ConsumerWidget {
  const _AiTaskCenterDialog();

  String _elapsedText(BackgroundAiTask t) {
    final end = t.finishedAt ?? DateTime.now();
    final secs = end.difference(t.startedAt).inSeconds.clamp(0, 86400);
    if (secs < 60) return '${secs}s';
    final min = secs ~/ 60;
    final rem = secs % 60;
    return '${min}m${rem.toString().padLeft(2, '0')}s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(aiTaskCenterProvider);
    final cs = Theme.of(context).colorScheme;
    final hasFinished = tasks.any((t) => t.isFinished);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.task_alt_rounded, size: 20),
          const SizedBox(width: 8),
          const Expanded(child: Text('应用内后台 AI 任务')),
          if (hasFinished)
            TextButton(
              onPressed: () =>
                  ref.read(aiTaskCenterProvider.notifier).clearFinished(),
              child: const Text('清理已完成'),
            ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: tasks.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: Text('当前没有后台任务')),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: tasks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final t = tasks[tasks.length - 1 - index];
                  final (Color badgeColor, String badgeLabel) = switch (t
                      .status) {
                    AiTaskStatus.running => (cs.primary, '运行中'),
                    AiTaskStatus.completed => (Colors.green, '已完成'),
                    AiTaskStatus.failed => (cs.error, '失败'),
                    AiTaskStatus.cancelled => (cs.onSurfaceVariant, '已停止'),
                  };

                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: badgeColor.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: badgeColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '$badgeLabel · ${_elapsedText(t)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: badgeColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          t.errorMessage ?? t.detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: t.errorMessage != null
                                ? cs.error
                                : cs.onSurfaceVariant,
                          ),
                        ),
                        if (t.isRunning) ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(value: t.progress),
                        ],
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (t.novelId != null)
                              TextButton.icon(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  ref
                                      .read(
                                        workspaceNavigationRequestProvider
                                            .notifier,
                                      )
                                      .request(
                                        novelId: t.novelId!,
                                        section: t.targetSection,
                                        chapterId: t.targetChapterId,
                                      );
                                  ref
                                      .read(appRouterProvider)
                                      .go('/novel/${t.novelId!}');
                                },
                                icon: const Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 16,
                                ),
                                label: const Text('前往查看'),
                              ),
                            if (t.isRunning)
                              TextButton.icon(
                                onPressed: () => ref
                                    .read(aiTaskCenterProvider.notifier)
                                    .cancelTask(t.id),
                                icon: Icon(
                                  Icons.stop_circle_outlined,
                                  size: 16,
                                  color: cs.error,
                                ),
                                label: Text(
                                  '停止',
                                  style: TextStyle(color: cs.error),
                                ),
                              )
                            else
                              TextButton(
                                onPressed: () => ref
                                    .read(aiTaskCenterProvider.notifier)
                                    .dismissTask(t.id),
                                child: const Text('移除'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
