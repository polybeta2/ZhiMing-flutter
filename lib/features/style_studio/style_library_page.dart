import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/database/app_database.dart';
import '../../core/database/novel_repository.dart';
import '../../core/llm/llm_types.dart';
import '../../core/llm/provider_client_factory.dart';
import '../../core/llm/stream_progress.dart';
import '../../core/llm/token_usage_ledger.dart';
import '../../core/prompts/prompt_library.dart';
import '../../core/security/api_key_vault.dart';
import '../../core/tasks/ai_task_center.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/utils/text_encoding.dart';
import '../../core/widgets/effort_selector_bar.dart';
import '../../core/widgets/streaming_status_chip.dart';
import '../../core/widgets/thinking_process_card.dart';
import '../../core/widgets/zm_widgets.dart';
import '../../domain/models/style_models.dart';
import '../../domain/style/builtin_style_presets.dart';
import '../../domain/style/style_card_renderer.dart';
import '../../domain/style/style_distillation_service.dart';
import 'style_profile_editor_page.dart';

/// 文风库主页面：蒸馏新档案、多档案融合、JSON 导入导出、档案详情编辑与追加增量蒸馏
class StyleLibraryPage extends ConsumerWidget {
  const StyleLibraryPage({super.key});

  Future<void> _openDistill(
    BuildContext context, {
    StyleProfileData? augmentTarget,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _StyleDistillSheet(augmentTarget: augmentTarget),
    );
  }

  Future<void> _exportJson(
    BuildContext context,
    List<StyleProfileData> profiles,
  ) async {
    if (profiles.isEmpty) {
      showZmSnackBar(context, '当前没有可导出的文风档案');
      return;
    }
    final content = const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final p in profiles) p.toJson()]);
    final name =
        'zhiming-styles-${DateTime.now().millisecondsSinceEpoch}.json';
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出全部文风档案',
        fileName: name,
      );
      if (path != null) {
        await File(path).writeAsString(content);
        if (context.mounted) showZmSnackBar(context, '已导出 ${profiles.length} 份文风档案');
      }
    } else {
      final tmp = await getTemporaryDirectory();
      final f = File(p.join(tmp.path, name));
      await f.writeAsString(content);
      await Share.shareXFiles([XFile(f.path)], subject: name);
    }
  }

  Future<void> _importJson(BuildContext context, WidgetRef ref) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    try {
      final raw = jsonDecode(await File(path).readAsString());
      final list = raw is List ? raw : (raw is Map ? [raw] : const []);
      final db = ref.read(appDatabaseProvider);
      final existingIds = (await db.getStyleProfiles()).map((e) => e.id).toSet();
      var added = 0;
      var updated = 0;
      for (final item in list) {
        final profile = StyleProfileData.fromJson(item);
        if (existingIds.contains(profile.id)) {
          updated++;
        } else {
          added++;
        }
        await db.upsertStyleProfile(
          StyleProfilesCompanion.insert(
            id: profile.id,
            name: profile.name,
            payloadJson: profile.toJsonString(),
            updatedAt: DateTime.now(),
          ),
        );
      }
      if (context.mounted) {
        showZmSnackBar(context, '导入成功：新增 $added 份，覆盖 $updated 份');
      }
    } catch (e) {
      if (context.mounted) showZmSnackBar(context, 'JSON 导入失败：$e', isError: true);
    }
  }

  Future<void> _openFusion(
    BuildContext context,
    WidgetRef ref,
    List<StyleProfileData> profiles,
  ) async {
    if (profiles.length < 2) {
      showZmSnackBar(context, '至少需要 2 份文风档案才能融合');
      return;
    }
    var baseId = profiles.first.id;
    var voiceId = baseId;
    var syntaxId = baseId;
    var dictionId = baseId;
    var rhythmId = baseId;
    var dialogueId = baseId;
    var emotionId = baseId;
    final nameCtrl = TextEditingController(text: '融合文风');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          Widget layerPicker(
            String label,
            String val,
            ValueChanged<String> onChanged,
          ) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DropdownButtonFormField<String>(
                initialValue: val,
                decoration: InputDecoration(labelText: label, isDense: true),
                items: [
                  for (final p in profiles)
                    DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) {
                  if (v != null) setModal(() => onChanged(v));
                },
              ),
            );
          }

          return AlertDialog(
            title: const Text('多档案按层融合'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: '新档案名称'),
                    ),
                    const SizedBox(height: 10),
                    layerPicker('基底档案（示范与小结）', baseId, (v) {
                      baseId = v;
                      voiceId = v;
                      syntaxId = v;
                      dictionId = v;
                      rhythmId = v;
                      dialogueId = v;
                      emotionId = v;
                    }),
                    layerPicker('叙事声音层', voiceId, (v) => voiceId = v),
                    layerPicker('句法节奏层', syntaxId, (v) => syntaxId = v),
                    layerPicker('词汇意象层', dictionId, (v) => dictionId = v),
                    layerPicker('场景节奏层', rhythmId, (v) => rhythmId = v),
                    layerPicker('对白潜台词层', dialogueId, (v) => dialogueId = v),
                    layerPicker('情绪载体层', emotionId, (v) => emotionId = v),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('生成融合档案'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      final base = profiles.firstWhere((p) => p.id == baseId);
      final fused = StyleFusion.fuse(
        name: nameCtrl.text,
        base: base,
        participants: profiles,
        choices: StyleFusionChoices(
          voiceId: voiceId,
          syntaxId: syntaxId,
          dictionId: dictionId,
          rhythmId: rhythmId,
          dialogueId: dialogueId,
          emotionId: emotionId,
        ),
      );
      if (fused != null) {
        await ref
            .read(appDatabaseProvider)
            .upsertStyleProfile(
              StyleProfilesCompanion.insert(
                id: fused.id,
                name: fused.name,
                payloadJson: fused.toJsonString(),
                updatedAt: DateTime.now(),
              ),
            );
        if (context.mounted) showZmSnackBar(context, '已生成融合档案《${fused.name}》');
      }
    }
    nameCtrl.dispose();
  }

  Widget _buildProfileCard(
    BuildContext context, {
    required AppDatabase db,
    required StyleProfileData p,
    required bool isBuiltIn,
    required bool isCustomized,
    String? subtitleHint,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.all(AppTokens.s3),
        title: Row(
          children: [
            Flexible(
              child: Text(
                p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 6),
            if (isBuiltIn)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '内置',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: cs.onSecondaryContainer,
                  ),
                ),
              )
            else
              Chip(
                label: Text(
                  '置信 ${p.confidence}',
                  style: const TextStyle(fontSize: 10),
                ),
                visualDensity: VisualDensity.compact,
              ),
            if (isCustomized) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '已自定义',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: cs.onTertiaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (subtitleHint != null && subtitleHint.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitleHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ],
            if (p.fingerprintSummary.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                p.fingerprintSummary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (p.tags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final t in p.tags.take(6))
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        t,
                        style: TextStyle(fontSize: 11, color: cs.primary),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
        trailing: isBuiltIn
            ? (isCustomized
                  ? IconButton(
                      tooltip: '恢复默认',
                      icon: const Icon(Icons.restore_rounded),
                      onPressed: () async {
                        final ok = await showZmConfirmDialog(
                          context,
                          title: '恢复「${p.name}」为出厂默认？',
                          message: '仅重置你的本地修改，已绑定此文风的作品保持绑定。',
                          confirmLabel: '恢复默认',
                          destructive: true,
                        );
                        if (ok) {
                          await db.resetBuiltInStyleOverride(p.id);
                          if (context.mounted) {
                            showZmSnackBar(context, '已恢复出厂默认');
                          }
                        }
                      },
                    )
                  : const Icon(Icons.chevron_right))
            : IconButton(
                icon: Icon(Icons.delete_outline, color: cs.error),
                onPressed: () async {
                  final ok = await showZmConfirmDialog(
                    context,
                    title: '删除文风档案「${p.name}」？',
                    message: '所有绑定该档案的作品将自动解绑。',
                    confirmLabel: '删除',
                    destructive: true,
                  );
                  if (ok) {
                    await db.deleteStyleProfileUnbinding(p.id);
                  }
                },
              ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => StyleProfileEditorPage(
              profile: p,
              isCustomizedBuiltIn: isCustomized,
              onAugment: () => _openDistill(context, augmentTarget: p),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(appDatabaseProvider);
    final cs = Theme.of(context).colorScheme;

    return StreamBuilder<List<StyleProfile>>(
      stream: db.watchStyleProfiles(),
      builder: (context, snap) {
        final rows = snap.data ?? const [];
        final allProfiles = BuiltInStylePresets.mergeWithDbRows(rows);
        final customProfiles = allProfiles
            .where((p) => !BuiltInStylePresets.isBuiltInId(p.id))
            .toList();
        final customizedBuiltIns = BuiltInStylePresets.customizedBuiltInIds(
          rows,
        );
        final builtInById = {
          for (final p in allProfiles)
            if (BuiltInStylePresets.isBuiltInId(p.id)) p.id: p,
        };

        return Scaffold(
          appBar: AppBar(
            title: const Text('文风库'),
            actions: [
              IconButton(
                tooltip: '多档案按层融合',
                icon: const Icon(Icons.merge_type_rounded),
                onPressed: () => _openFusion(context, ref, allProfiles),
              ),
              PopupMenuButton<String>(
                tooltip: '导入 / 导出',
                onSelected: (v) {
                  if (v == 'import') _importJson(context, ref);
                  if (v == 'export') _exportJson(context, allProfiles);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'import',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.file_upload_outlined),
                      title: Text('导入 JSON 档案'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'export',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.file_download_outlined),
                      title: Text('导出全部为 JSON'),
                    ),
                  ),
                ],
              ),
              FilledButton.icon(
                onPressed: () => _openDistill(context),
                icon: const Icon(Icons.science_outlined, size: 18),
                label: const Text('蒸馏文风'),
              ),
              const SizedBox(width: AppTokens.s3),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: ListView(
                padding: const EdgeInsets.all(AppTokens.s4),
                children: [
                  if (customProfiles.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '我的文风档案（${customProfiles.length}）',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    for (final p in customProfiles) ...[
                      _buildProfileCard(
                        context,
                        db: db,
                        p: p,
                        isBuiltIn: false,
                        isCustomized: false,
                      ),
                      const SizedBox(height: AppTokens.s3),
                    ],
                    const SizedBox(height: AppTokens.s2),
                  ],
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '内置精选文风（${BuiltInStylePresets.all.length} 套 · 点击可编辑，支持直接绑定与融合）',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final cat in BuiltInStylePresets.categories) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 6),
                      child: Text(
                        cat,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: cs.primary,
                        ),
                      ),
                    ),
                    for (final spec
                        in BuiltInStylePresets.all.where(
                          (s) => s.category == cat,
                        )) ...[
                      _buildProfileCard(
                        context,
                        db: db,
                        p: builtInById[spec.id] ?? spec.build(),
                        isBuiltIn: true,
                        isCustomized: customizedBuiltIns.contains(spec.id),
                        subtitleHint: '${spec.subtitle} · 适用：${spec.bestFor}',
                      ),
                      const SizedBox(height: AppTokens.s3),
                    ],
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StyleDistillSheet extends ConsumerStatefulWidget {
  const _StyleDistillSheet({this.augmentTarget});
  final StyleProfileData? augmentTarget;

  @override
  ConsumerState<_StyleDistillSheet> createState() => _StyleDistillSheetState();
}

class _StyleDistillSheetState extends ConsumerState<_StyleDistillSheet> {
  int _sourceTab = 0; // 0: 粘贴, 1: 导入 txt, 2: 书库选书
  final _textCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  final _progress = StreamProgressTracker();

  String _loadedText = '';
  int _loadedChars = 0;
  String? _cachedRaw;
  bool _running = false;
  String _stageText = '';
  ReasoningEffort? _effort;
  String? _error;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    _loadCache();
  }

  Future<void> _loadCache() async {
    if (widget.augmentTarget != null) return;
    final jsonStr = await ref
        .read(appDatabaseProvider)
        .loadStyleDistillCache();
    if (jsonStr == null || !mounted) return;
    try {
      final map = jsonDecode(jsonStr) as Map<String, dynamic>;
      setState(() {
        _cachedRaw = map['analysisRaw']?.toString();
        _loadedText = map['sourceText']?.toString() ?? '';
        _loadedChars = _loadedText.length;
        _noteCtrl.text = map['sourceNote']?.toString() ?? '';
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    // 保留运行中蒸馏任务于全局 AiTaskCenter，仅销毁本地控制器
    _progress.dispose();
    _textCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTxt() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['txt', 'md'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    final text = await TextEncoding.loadFile(path);
    if (!mounted) return;
    setState(() {
      _loadedText = text;
      _loadedChars = text.length;
      if (_noteCtrl.text.trim().isEmpty) {
        _noteCtrl.text = p.basenameWithoutExtension(path);
      }
    });
  }

  Future<void> _pickFromLibrary(Novel novel) async {
    final bundle = await ref.read(novelRepositoryProvider).loadBundle(novel.id);
    if (bundle == null || !mounted) return;
    final full = bundle.allChaptersInOrder
        .where((c) => c.chapter.content.trim().isNotEmpty)
        .map((c) => '${c.chapter.title}\n${c.chapter.content}')
        .join('\n\n');
    setState(() {
      _loadedText = full;
      _loadedChars = full.length;
      _noteCtrl.text = '书库《${novel.title}》';
    });
  }

  String get _effectiveText =>
      _sourceTab == 0 ? _textCtrl.text : _loadedText;

  Future<void> _start({bool useCache = false}) async {
    final provider = ref.read(defaultProviderProvider);
    if (provider == null) {
      setState(() => _error = '请先在「设置 → 模型提供商」配置模型');
      return;
    }
    final text = useCache ? _loadedText : _effectiveText;
    if (text.trim().length < 300) {
      setState(() => _error = '样本文本至少需要 300 字才能稳定提取文风机制');
      return;
    }

    setState(() {
      _running = true;
      _error = null;
      _stageText = '准备中…';
    });
    final cancel = CancelToken();
    _cancel = cancel;
    _progress.begin();

    final vault = ref.read(apiKeyVaultProvider);
    final lib = ref.read(promptLibraryProvider);
    final db = ref.read(appDatabaseProvider);
    final ledger = ref.read(tokenUsageLedgerProvider.notifier);
    final taskCenter = ref.read(aiTaskCenterProvider.notifier);
    final sourceNote = _noteCtrl.text.trim();
    final cachedRaw = useCache ? _cachedRaw : null;
    final augmentTarget = widget.augmentTarget;
    final effort = _effort;

    final taskCompleter = Completer<void>();
    taskCenter.startTask(
      key: 'style_distill:${augmentTarget?.id ?? 'new'}',
      title: sourceNote.isEmpty ? '提取文风档案' : '提取文风《$sourceNote》',
      detail: '准备样本分析…',
      externalCancelToken: cancel,
      runner: (handle) async {
        try {
          final client = await createClientForProvider(
            provider,
            vault,
            defaultReasoningEffort: effort,
          );
          final service = StyleDistillationService(
            client: client,
            library: lib,
            providerExtra: provider.systemPromptExtra,
            contextBudgetChars: provider.contextBudgetChars,
          );

          await for (final ev in service.distill(
            sourceText: text,
            sourceNote: sourceNote,
            cachedAnalysisRaw: cachedRaw,
            augmentTarget: augmentTarget,
            cancelToken: handle.cancelToken,
          )) {
            switch (ev) {
              case StyleDistillStage(:final label):
                handle.update(detail: label);
                if (mounted) setState(() => _stageText = label);
              case StyleDistillStreamDelta(:final event):
                if (mounted) _progress.handle(event);
                if (event is UsageReport) {
                  unawaited(
                    ledger.recordUsage(
                      usage: event,
                      category: UsageCategory.style,
                      provider: provider,
                      effort: effort,
                    ),
                  );
                }
              case StyleDistillAnalysisReady(:final rawAnalysisJson):
                await db.saveStyleDistillCache(
                  jsonEncode({
                    'sourceText': text,
                    'sourceNote': sourceNote,
                    'analysisRaw': rawAnalysisJson,
                  }),
                );
              case StyleDistillCompleted(:final profile):
                await db.upsertStyleProfile(
                  StyleProfilesCompanion.insert(
                    id: profile.id,
                    name: profile.name,
                    payloadJson: profile.toJsonString(),
                    updatedAt: DateTime.now(),
                  ),
                );
                await db.deleteStyleDistillCache();
                if (mounted) {
                  showZmSnackBar(context, '文风档案《${profile.name}》已入库');
                  Navigator.of(context).pop();
                }
            }
          }
        } catch (e) {
          if (mounted) setState(() => _error = '$e');
          rethrow;
        } finally {
          if (mounted) {
            _progress.finish();
            setState(() => _running = false);
          }
          if (!taskCompleter.isCompleted) taskCompleter.complete();
        }
      },
    );
    await taskCompleter.future;
  }

  @override
  Widget build(BuildContext context) {
    final novels = ref.watch(novelsStreamProvider).valueOrNull ?? const [];
    final cs = Theme.of(context).colorScheme;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: const EdgeInsets.all(AppTokens.s4),
        children: [
          Text(
            widget.augmentTarget == null
                ? '蒸馏新文风档案'
                : '追加样本增量蒸馏 · ${widget.augmentTarget!.name}',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          if (_cachedRaw != null && !_running)
            Card(
              color: cs.primaryContainer.withValues(alpha: 0.4),
              child: ListTile(
                leading: const Icon(Icons.restore_rounded),
                title: const Text('检测到上次中断的蒸馏（S2 机制分析已完成）'),
                subtitle: Text('来源：${_noteCtrl.text}（$_loadedChars 字）'),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    TextButton(
                      onPressed: () async {
                        await ref
                            .read(appDatabaseProvider)
                            .deleteStyleDistillCache();
                        setState(() => _cachedRaw = null);
                      },
                      child: const Text('放弃'),
                    ),
                    FilledButton(
                      onPressed: () => _start(useCache: true),
                      child: const Text('从 S3 恢复'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 10),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('粘贴样章')),
              ButtonSegment(value: 1, label: Text('导入 TXT')),
              ButtonSegment(value: 2, label: Text('书库选书')),
            ],
            selected: {_sourceTab},
            onSelectionChanged: _running
                ? null
                : (s) => setState(() => _sourceTab = s.first),
          ),
          const SizedBox(height: 12),
          if (_sourceTab == 0)
            TextField(
              controller: _textCtrl,
              minLines: 6,
              maxLines: 12,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: '粘贴样本文本（当前 ${_textCtrl.text.length} 字）',
                hintText: '建议提供 3000 字以上或整本小说，只分析语言机制，不提取情节与设定…',
                alignLabelWithHint: true,
              ),
            )
          else if (_sourceTab == 1)
            Card(
              child: ListTile(
                leading: const Icon(Icons.upload_file_rounded),
                title: Text(
                  _loadedChars > 0 ? '已载入文件（$_loadedChars 字）' : '选择本地 TXT / MD 文件',
                ),
                subtitle: const Text('自动探测 UTF-8 / UTF-16 / GBK 编码，百万字不卡顿'),
                trailing: FilledButton.tonal(
                  onPressed: _running ? null : _pickTxt,
                  child: const Text('选择文件'),
                ),
              ),
            )
          else
            Card(
              child: novels.isEmpty
                  ? const ListTile(title: Text('书库暂无作品'))
                  : Column(
                      children: [
                        for (final n in novels)
                          ListTile(
                            title: Text(n.title),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _running ? null : () => _pickFromLibrary(n),
                          ),
                      ],
                    ),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(
              labelText: '来源备注（可选）',
              hintText: '例如：冷峻推理风样章',
            ),
          ),
          const SizedBox(height: 12),
          EffortSelectorBar(
            value: _effort,
            provider: ref.watch(defaultProviderProvider),
            enabled: !_running,
            compact: true,
            onChanged: (v) => setState(() => _effort = v),
          ),
          if (_running) ...[
            const SizedBox(height: 14),
            Text(_stageText, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Row(
              children: [
                StreamingStatusChip(tracker: _progress),
                const Spacer(),
                TextButton(
                  onPressed: () => _cancel?.cancel(),
                  child: const Text('停止'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ThinkingProcessCard(tracker: _progress, maxExpandedHeight: 140),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _running ? null : () => _start(),
            icon: const Icon(Icons.science_outlined),
            label: const Text('开始四阶段蒸馏'),
          ),
        ],
      ),
    );
  }
}
