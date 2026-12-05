import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/database/novel_repository.dart';
import '../../core/llm/llm_types.dart';
import '../../core/llm/provider_client_factory.dart';
import '../../core/llm/stream_progress.dart';
import '../../core/llm/token_usage_ledger.dart';
import '../../core/prompts/prompt_library.dart';
import '../../core/prompts/prompt_limits.dart';
import '../../core/prompts/prompt_templates.dart';
import '../../core/security/api_key_vault.dart';
import '../../core/tasks/ai_task_center.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/widgets/effort_selector_bar.dart';
import '../../core/widgets/streaming_status_chip.dart';
import '../../core/widgets/thinking_process_card.dart';
import '../../domain/models/novel_domain.dart';
import '../../domain/writing/chapter_ledger.dart';
import '../../domain/writing/context_builder.dart';
import '../../domain/writing/fact_review_service.dart';
import '../../domain/writing/writing_director_composer.dart';
import '../../domain/writing/writing_director_config.dart';

/// 自动撰写流水线（修复原版 B3 三大缺陷：URL 安全校验、建档喂 reasoning 事件、空章 R18 语言回退细纲/梗概）
class AutoWriteSheet extends ConsumerStatefulWidget {
  const AutoWriteSheet({
    super.key,
    required this.novelId,
    this.resolveStyleCard,
    this.resolveSourceWindow,
  });

  final String novelId;
  final Future<String?> Function(NovelBundle bundle)? resolveStyleCard;
  final Future<String?> Function(NovelBundle bundle, ChapterBundle ch)?
  resolveSourceWindow;

  @override
  ConsumerState<AutoWriteSheet> createState() => _AutoWriteSheetState();
}

class _AutoWriteSheetState extends ConsumerState<AutoWriteSheet> {
  int _wordTarget = 2000;
  ReasoningEffort? _effort;
  bool _antiAIInline = true;
  bool _enableFactReviewGate = true;
  bool _running = false;
  String _status = '准备就绪';
  int _done = 0;
  int _total = 0;
  final List<String> _completed = [];
  String? _error;

  final _progress = StreamProgressTracker();
  CancelToken? _cancel;

  @override
  void dispose() {
    // 后台撰写任务交由全局 AiTaskCenter 托管，关闭弹窗或退出书架不中断撰写
    _progress.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final provider = ref.read(defaultProviderProvider);
    if (provider == null) {
      setState(() => _error = '尚未配置默认模型提供商，请先前往设置。');
      return;
    }
    final repo = ref.read(novelRepositoryProvider);
    var bundle = await repo.loadBundle(widget.novelId);
    if (bundle == null) return;

    final allChapters = bundle.allChaptersInOrder
        .where((c) => !c.chapter.isOriginal)
        .toList();
    if (allChapters.isEmpty) {
      setState(() => _error = '全书暂无可写章节。');
      return;
    }
    final missingOutline = allChapters.any(
      (c) => (c.chapter.detailedOutline ?? '').trim().isEmpty,
    );
    if (missingOutline) {
      setState(() => _error = '自动撰写要求全书非原作章节均已填写细纲，请先到「大纲与伏笔」页补全。');
      return;
    }
    final targets = allChapters
        .where((c) => c.chapter.content.trim().isEmpty)
        .toList();
    if (targets.isEmpty) {
      setState(() => _error = '没有待写的空白章节。');
      return;
    }

    final toolProvider = ref.read(fastToolProviderProvider) ?? provider;
    LLMClient client;
    LLMClient toolClient;
    try {
      client = await createClientForProvider(
        provider,
        ref.read(apiKeyVaultProvider),
        defaultReasoningEffort: _effort,
      );
      toolClient = toolProvider.id == provider.id
          ? client
          : await createClientForProvider(
              toolProvider,
              ref.read(apiKeyVaultProvider),
              defaultReasoningEffort: _effort,
            );
    } catch (e) {
      setState(() => _error = '$e');
      return;
    }

    setState(() {
      _running = true;
      _error = null;
      _done = 0;
      _total = targets.length;
      _completed.clear();
    });
    final cancel = CancelToken();
    _cancel = cancel;

    final taskCenter = ref.read(aiTaskCenterProvider.notifier);
    final ledger = ref.read(tokenUsageLedgerProvider.notifier);
    final db = ref.read(appDatabaseProvider);
    final lib = ref.read(promptLibraryProvider);
    final directorCfg = await WritingDirectorStore.load(widget.novelId);
    final novelId = widget.novelId;
    final resolveStyle = widget.resolveStyleCard;
    final resolveSource = widget.resolveSourceWindow;
    final wordTarget = _wordTarget;
    final effort = _effort;
    final antiAiInline = _antiAIInline;
    final enableFactGate = _enableFactReviewGate;
    final config = GenerationConfig(
      temperature: provider.temperature,
      maxTokens: provider.maxTokens,
      enablePromptCacheControl: true,
    );

    final doneCompleter = Completer<void>();
    taskCenter.startTask(
      key: 'autowrite:$novelId',
      title: '自动撰写《${bundle.novel.title}》',
      detail: '准备撰写 ${targets.length} 章…',
      novelId: novelId,
      targetSection: 0,
      externalCancelToken: cancel,
      runner: (handle) async {
        var doneCount = 0;
        final totalCount = targets.length;
        try {
          for (final item in targets) {
            if (handle.isCancelled) break;
            final currentBundle = await repo.loadBundle(novelId);
            if (currentBundle == null) break;
            bundle = currentBundle;
            final freshCh = currentBundle.allChaptersInOrder
                .where((c) => c.chapter.id == item.chapter.id)
                .firstOrNull;
            if (freshCh == null) continue;

            handle.update(
              detail: '撰写《${freshCh.chapter.title}》（${doneCount + 1}/$totalCount）…',
              progress: totalCount > 0 ? doneCount / totalCount : null,
            );
            if (mounted) {
              setState(() => _status = '撰写《${freshCh.chapter.title}》…');
            }

            // 1) 组装上下文（修复原版 B3：空章 R18 语言探测回退到细纲/梗概）
            String? r18Text;
            if (currentBundle.novel.r18Enabled) {
              final sample = (freshCh.chapter.detailedOutline ?? '').isNotEmpty
                  ? freshCh.chapter.detailedOutline!
                  : currentBundle.novel.synopsis;
              r18Text = await lib.r18Supplement(sample);
            }
            final styleCard = await resolveStyle?.call(currentBundle);
            final sourceWindow = await resolveSource?.call(
              currentBundle,
              freshCh,
            );
            final antiAiText = antiAiInline
                ? lib.resolvedText(PromptID.antiAIInline)
                : null;
            final directorBlock = WritingDirectorComposer.composeStaticBlock(
              directorCfg,
              r18Enabled: currentBundle.novel.r18Enabled,
              library: lib,
            );
            final budget = PromptTemplates.adjustedInputBudget(
              provider.contextBudgetChars,
              [
                r18Text,
                styleCard,
                antiAiText,
                directorBlock.isEmpty ? null : directorBlock,
                provider.systemPromptExtra,
              ],
            );
            final ctx = ContextBuilder.buildContinueContext(
              chapter: freshCh,
              bundle: currentBundle,
              budgetChars: budget,
              styleCard: styleCard,
              sourceWindow: sourceWindow,
              directorConfig: directorCfg,
              promptLibrary: lib,
            );
            final writeMsgs = PromptTemplates.writing(
              library: lib,
              invariantExtras: [provider.systemPromptExtra, antiAiText, r18Text],
              staticContext: ctx.staticPrefix,
              renderedContext: ctx.dynamicSuffix.isNotEmpty
                  ? ctx.dynamicSuffix
                  : ctx.rendered,
              wordTarget: wordTarget,
            );

            if (mounted) _progress.begin();
            final draftBuf = StringBuffer();
            UsageReport? draftUsage;
            await for (final ev in client.streamChat(
              writeMsgs,
              config: config,
              cancelToken: handle.cancelToken,
            )) {
              if (mounted) _progress.handle(ev);
              if (ev is StreamRetryReset) {
                draftBuf.clear();
                draftUsage = null;
              } else if (ev is ContentDelta) {
                draftBuf.write(ev.text);
              } else if (ev is UsageReport) {
                draftUsage = ev;
              }
            }
            if (draftUsage != null) {
              unawaited(
                ledger.recordUsage(
                  usage: draftUsage,
                  category: UsageCategory.writing,
                  provider: provider,
                  novelId: novelId,
                  chapterId: freshCh.chapter.id,
                  chapterTitle: freshCh.chapter.title,
                  effort: effort,
                ),
              );
            }
            if (handle.isCancelled) break;

            var draft = draftBuf.toString().trim();
            if (draft.length < 200) {
              if (mounted) {
                setState(
                  () => _error =
                      '《${freshCh.chapter.title}》输出过短（${draft.length} 字），已自动停机保护；之前章节已保存。',
                );
              }
              break;
            }

            // 1.5) 可选 5 维事实审稿拦截门（遇阻断硬伤至多自动定点修复 1 次）
            var fixedBlockingCount = 0;
            if (enableFactGate) {
              handle.update(
                detail: '5 维事实审稿《${freshCh.chapter.title}》…',
              );
              if (mounted) {
                setState(() => _status = '5 维事实审稿《${freshCh.chapter.title}》…');
              }
              final reviewer = FactReviewService(
                client: toolClient,
                library: lib,
                providerExtra: toolProvider.systemPromptExtra,
              );
              final truthArchive = FactReviewService.buildTruthArchive(
                chapter: freshCh,
                bundle: currentBundle,
                draftContent: draft,
                sourceWindow: sourceWindow,
                maxChars: toolProvider.contextBudgetChars >= 80000 ? 48000 : 24000,
              );
              try {
                if (mounted) _progress.begin();
                UsageReport? revUsage;
                final reviewRes = await reviewer.review(
                  truthArchive: truthArchive,
                  chapterTitle: freshCh.chapter.title,
                  draftContent: draft,
                  maxTokens: toolProvider.maxTokens,
                  onEvent: (ev) {
                    if (mounted) _progress.handle(ev);
                    if (ev is StreamRetryReset) revUsage = null;
                    if (ev is UsageReport) revUsage = ev;
                  },
                  cancelToken: handle.cancelToken,
                );
                if (revUsage != null) {
                  unawaited(
                    ledger.recordUsage(
                      usage: revUsage,
                      category: UsageCategory.factReview,
                      provider: toolProvider,
                      novelId: novelId,
                      chapterId: freshCh.chapter.id,
                      chapterTitle: freshCh.chapter.title,
                      effort: effort,
                    ),
                  );
                }
                if (handle.isCancelled) break;
                if (reviewRes.hasBlocking) {
                  fixedBlockingCount = reviewRes.blockingIssues.length;
                  if (mounted) {
                    setState(
                      () => _status =
                          '发现 $fixedBlockingCount 处硬伤，自动定点勘误《${freshCh.chapter.title}》…',
                    );
                  }
                  if (mounted) _progress.begin();
                  UsageReport? fixUsage;
                  final fixed = await reviewer.applyFixes(
                    truthArchive: truthArchive,
                    chapterTitle: freshCh.chapter.title,
                    draftContent: draft,
                    issues: reviewRes.blockingIssues,
                    priorReviewReply: reviewRes.rawJsonReply,
                    maxTokens: toolProvider.maxTokens,
                    onEvent: (ev) {
                      if (mounted) _progress.handle(ev);
                      if (ev is StreamRetryReset) fixUsage = null;
                      if (ev is UsageReport) fixUsage = ev;
                    },
                    cancelToken: handle.cancelToken,
                  );
                  if (fixUsage != null) {
                    unawaited(
                      ledger.recordUsage(
                        usage: fixUsage,
                        category: UsageCategory.factReview,
                        provider: toolProvider,
                        novelId: novelId,
                        chapterId: freshCh.chapter.id,
                        chapterTitle: freshCh.chapter.title,
                        effort: effort,
                      ),
                    );
                  }
                  if (handle.isCancelled) break;
                  if (fixed.length >= 200) {
                    await repo.takeSnapshot(
                      chapterId: freshCh.chapter.id,
                      content: draft,
                      triggerType: 'factReview',
                    );
                    draft = fixed;
                  }
                }
              } on FormatException {
                // 审稿偶发 JSON 失真时不阻断整批流水线，继续落盘原草稿
              }
            }

            await repo.takeSnapshot(
              chapterId: freshCh.chapter.id,
              content: freshCh.chapter.content,
              triggerType: 'ai_insert',
            );
            await repo.saveChapterContent(
              novelId: novelId,
              chapterId: freshCh.chapter.id,
              content: draft,
            );

            // 2) 活体账本建档摘要（单次提取摘要 + 角色状态变动 + 关系/时间线并自动写回 DB）
            handle.update(detail: '活体建档《${freshCh.chapter.title}》…');
            if (mounted) {
              setState(() => _status = '活体建档《${freshCh.chapter.title}》…');
            }
            final charNameById = {
              for (final c in currentBundle.characters) c.id: c.name,
            };
            final relHints = [
              for (final r in currentBundle.relations.take(20))
                if (charNameById[r.sourceCharacterId] != null &&
                    charNameById[r.targetCharacterId] != null)
                  '${charNameById[r.sourceCharacterId]} ↔ ${charNameById[r.targetCharacterId]}［${r.relationType}·${r.line}］：${r.label}',
            ];
            final chapterOrder =
                currentBundle.globalIndexMap()[freshCh.chapter.id] ??
                freshCh.chapter.sortOrder;
            final sumMsgs = PromptTemplates.applyingExtra(
              toolProvider.systemPromptExtra,
              PromptTemplates.summarize(
                library: lib,
                content: draft,
                title: freshCh.chapter.title,
                existingCharacters: currentBundle.characters
                    .map((c) => c.name)
                    .toList(),
                openForeshadowings: currentBundle.foreshadowings
                    .where((f) => f.status != 'resolved')
                    .map((f) => f.title)
                    .toList(),
                existingRelations: relHints,
              ),
            );
            if (mounted) _progress.begin();
            final rawSum = StringBuffer();
            UsageReport? sumUsage;
            await for (final ev in toolClient.streamChat(
              sumMsgs,
              config: GenerationConfig(
                temperature: 0.2,
                maxTokens: math.max(toolProvider.maxTokens, 12288),
                jsonMode: true,
                reasoningEffort: ReasoningEffort.none,
                enablePromptCacheControl: true,
              ),
              cancelToken: handle.cancelToken,
            )) {
              if (mounted) _progress.handle(ev);
              if (ev is StreamRetryReset) {
                rawSum.clear();
                sumUsage = null;
              } else if (ev is ContentDelta) {
                rawSum.write(ev.text);
              } else if (ev is UsageReport) {
                sumUsage = ev;
              }
            }
            if (sumUsage != null) {
              unawaited(
                ledger.recordUsage(
                  usage: sumUsage,
                  category: UsageCategory.summary,
                  provider: toolProvider,
                  novelId: novelId,
                  chapterId: freshCh.chapter.id,
                  chapterTitle: freshCh.chapter.title,
                  effort: ReasoningEffort.none,
                ),
              );
            }
            if (handle.isCancelled) break;

            final extraction = ChapterLedgerExtraction.tryParse(rawSum.toString());
            if (extraction == null) {
              if (mounted) {
                setState(
                  () => _error =
                      '《${freshCh.chapter.title}》正文已保存，但摘要 JSON 解析失败，已暂停；手动建档后可继续。',
                );
              }
              break;
            }
            final ledgerReport = await ChapterLedgerApplier.applyToDb(
              db: db,
              repo: repo,
              novelId: novelId,
              chapter: freshCh.chapter,
              chapterOrder: chapterOrder,
              extraction: extraction,
            );
            final tags = <String>[
              if (fixedBlockingCount > 0) '修复$fixedBlockingCount处矛盾',
              if (ledgerReport.updatedCharacters > 0)
                '状态+${ledgerReport.updatedCharacters}',
              if (ledgerReport.createdCharacters > 0)
                '新角色+${ledgerReport.createdCharacters}',
              if (ledgerReport.updatedRelations > 0)
                '关系+${ledgerReport.updatedRelations}',
              if (ledgerReport.addedTimelineEvents > 0)
                '时间线+${ledgerReport.addedTimelineEvents}',
              if (ledgerReport.createdWorldEntries > 0)
                '新设定+${ledgerReport.createdWorldEntries}',
            ];
            doneCount++;
            handle.update(
              detail: '已完成 $doneCount/$totalCount 章',
              progress: totalCount > 0 ? doneCount / totalCount : 1.0,
            );
            if (mounted) {
              setState(() {
                _done = doneCount;
                _completed.add(
                  tags.isEmpty
                      ? freshCh.chapter.title
                      : '${freshCh.chapter.title}（${tags.join('，')}）',
                );
              });
            }
          }

          if (mounted && _error == null) {
            setState(
              () => _status = handle.isCancelled
                  ? '已手动停止（完成 $doneCount / $totalCount 章，均已保存）'
                  : '自动撰写全部完成（$doneCount / $totalCount 章）',
            );
          }
        } catch (e) {
          if (mounted) setState(() => _error = '执行出错：$e（已完成章节均已保存）');
          rethrow;
        } finally {
          if (mounted) {
            _progress.finish();
            setState(() => _running = false);
          }
          if (!doneCompleter.isCompleted) doneCompleter.complete();
        }
      },
    );
    await doneCompleter.future;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tasks = ref.watch(aiTaskCenterProvider);
    final bgTask = tasks
        .where((t) => t.key == 'autowrite:${widget.novelId}')
        .firstOrNull;
    final bgRunning = bgTask != null && bgTask.isRunning;
    final anyRunning = _running || bgRunning;
    return Padding(
      padding: const EdgeInsets.all(AppTokens.s4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '自动撰写流水线',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline, color: Colors.orange, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '按顺序补齐空白章节（每章「撰写 → 5 维事实审稿门 → 活体建档自动推进角色状态」后落盘）。批量生成不保证每章完美，建议重要章仍逐章打磨。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Text('每章目标字数'),
              const Spacer(),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 1500, label: Text('1500')),
                  ButtonSegment(value: 2000, label: Text('2000')),
                  ButtonSegment(value: 3000, label: Text('3000')),
                ],
                selected: {_wordTarget},
                onSelectionChanged: anyRunning
                    ? null
                    : (s) => setState(() => _wordTarget = s.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          EffortSelectorBar(
            value: _effort,
            provider: ref.watch(defaultProviderProvider),
            enabled: !anyRunning,
            compact: true,
            onChanged: (v) => setState(() => _effort = v),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('去AI味 · 写作时自动约束'),
            value: _antiAIInline,
            onChanged: anyRunning
                ? null
                : (v) => setState(() => _antiAIInline = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('5 维事实审稿拦截门'),
            subtitle: const Text(
              '每章落盘前核查设定/时间线/连续性/人设信息壁垒/逻辑，发现阻断矛盾自动定点修复 1 次',
              style: TextStyle(fontSize: 12),
            ),
            value: _enableFactReviewGate,
            onChanged: anyRunning
                ? null
                : (v) => setState(() => _enableFactReviewGate = v),
          ),
          Builder(
            builder: (context) {
              final dirCfg = ref.watch(
                writingDirectorProvider(widget.novelId),
              );
              final novel = ref
                  .watch(novelStreamProvider(widget.novelId))
                  .valueOrNull;
              final labels = dirCfg.activeLabels(
                r18Enabled: novel?.r18Enabled ?? false,
              );
              if (labels.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final l in labels)
                      Chip(
                        label: Text(l, style: const TextStyle(fontSize: 11)),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                  ],
                ),
              );
            },
          ),
          if (_running || _total > 0) ...[
            const Divider(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _status,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text('$_done / $_total'),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: _total == 0 ? null : _done / _total,
              borderRadius: BorderRadius.circular(4),
            ),
            if (_running) ...[
              const SizedBox(height: 8),
              StreamingStatusChip(tracker: _progress),
              const SizedBox(height: 6),
              ThinkingProcessCard(tracker: _progress, maxExpandedHeight: 130),
            ],
          ] else if (bgRunning) ...[
            const Divider(),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          bgTask.detail.isEmpty ? '后台自动撰写运行中…' : bgTask.detail,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: bgTask.progress,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
          ],
          if (_completed.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '已完成：${_completed.join('、')}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (anyRunning) ...[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(_running ? '转入后台' : '后台继续'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () {
                    if (_running) {
                      _cancel?.cancel();
                    } else {
                      ref
                          .read(aiTaskCenterProvider.notifier)
                          .cancelByKey('autowrite:${widget.novelId}');
                    }
                  },
                  child: const Text('停止流水线'),
                ),
              ] else ...[
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('开始自动撰写'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
