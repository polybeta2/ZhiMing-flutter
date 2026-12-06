import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/widgets/zm_widgets.dart';
import '../../domain/models/style_models.dart';
import '../../domain/style/builtin_style_presets.dart';
import '../../domain/style/style_card_renderer.dart';

/// 通用文风档案编辑页（支持结构化表单编辑、完整 JSON 切换、内置文风覆写与恢复出厂默认、实时预览）
class StyleProfileEditorPage extends ConsumerStatefulWidget {
  const StyleProfileEditorPage({
    super.key,
    required this.profile,
    this.onAugment,
    this.isCustomizedBuiltIn = false,
  });

  final StyleProfileData profile;
  final VoidCallback? onAugment;
  final bool isCustomizedBuiltIn;

  @override
  ConsumerState<StyleProfileEditorPage> createState() =>
      _StyleProfileEditorPageState();
}

class _StyleProfileEditorPageState
    extends ConsumerState<StyleProfileEditorPage> {
  late StyleProfileData _draft;
  late bool _isCustomized;
  bool _jsonMode = false;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _fpCtrl;
  late final TextEditingController _mustCtrl;
  late final TextEditingController _avoidCtrl;
  late final TextEditingController _antiForbiddenCtrl;
  late final TextEditingController _antiCheckCtrl;
  late final TextEditingController _bannedMovesCtrl;
  late final TextEditingController _jsonCtrl;

  @override
  void initState() {
    super.initState();
    _draft = widget.profile.deepCopy();
    _isCustomized = widget.isCustomizedBuiltIn;
    _nameCtrl = TextEditingController();
    _fpCtrl = TextEditingController();
    _mustCtrl = TextEditingController();
    _avoidCtrl = TextEditingController();
    _antiForbiddenCtrl = TextEditingController();
    _antiCheckCtrl = TextEditingController();
    _bannedMovesCtrl = TextEditingController();
    _jsonCtrl = TextEditingController();
    _syncControllersFromDraft();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _fpCtrl.dispose();
    _mustCtrl.dispose();
    _avoidCtrl.dispose();
    _antiForbiddenCtrl.dispose();
    _antiCheckCtrl.dispose();
    _bannedMovesCtrl.dispose();
    _jsonCtrl.dispose();
    super.dispose();
  }

  static List<String> _linesFrom(TextEditingController c) => c.text
      .split('\n')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  void _syncControllersFromDraft() {
    _nameCtrl.text = _draft.name;
    _fpCtrl.text = _draft.fingerprintSummary;
    _mustCtrl.text = _draft.mustRules.join('\n');
    _avoidCtrl.text = _draft.avoidRules.join('\n');
    _antiForbiddenCtrl.text = _draft.antiAI.forbiddenPatterns.join('\n');
    _antiCheckCtrl.text = _draft.antiAI.revisionChecks.join('\n');
    _bannedMovesCtrl.text = _draft.diction.bannedMoves.join('\n');
    _jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(_draft.toJson());
  }

  StyleProfileData _applyFormToDraftCopy() {
    final copy = _draft.deepCopy();
    final trimmedName = _nameCtrl.text.trim();
    copy.name = trimmedName.isEmpty ? copy.name : trimmedName;
    copy.fingerprintSummary = _fpCtrl.text.trim();
    copy.mustRules = _linesFrom(_mustCtrl);
    copy.avoidRules = _linesFrom(_avoidCtrl);
    copy.antiAI.forbiddenPatterns = _linesFrom(_antiForbiddenCtrl);
    copy.antiAI.revisionChecks = _linesFrom(_antiCheckCtrl);
    copy.diction.bannedMoves = _linesFrom(_bannedMovesCtrl);
    return copy;
  }

  StyleProfileData? _tryParseJsonToDraftCopy({bool showError = false}) {
    try {
      final decoded = jsonDecode(_jsonCtrl.text);
      if (decoded is! Map) {
        throw const FormatException('根节点必须是 JSON 对象');
      }
      final map = Map<String, dynamic>.from(decoded);
      // 保留原始档案 ID，防止内置 ID 被误删或篡改导致绑定关系断链
      map['id'] = _draft.id;
      return StyleProfileData.fromJson(map);
    } catch (e) {
      if (showError && mounted) {
        showZmSnackBar(context, 'JSON 格式无效：$e', isError: true);
      }
      return null;
    }
  }

  void _switchMode(bool toJson) {
    if (toJson == _jsonMode) return;
    if (toJson) {
      _draft = _applyFormToDraftCopy();
      _jsonCtrl.text = const JsonEncoder.withIndent(
        '  ',
      ).convert(_draft.toJson());
      setState(() => _jsonMode = true);
    } else {
      final parsed = _tryParseJsonToDraftCopy(showError: true);
      if (parsed == null) return;
      _draft = parsed;
      _syncControllersFromDraft();
      setState(() => _jsonMode = false);
    }
  }

  StyleProfileData _currentPreviewProfile() {
    if (_jsonMode) {
      return _tryParseJsonToDraftCopy() ?? _draft;
    }
    return _applyFormToDraftCopy();
  }

  Future<void> _save() async {
    final StyleProfileData target;
    if (_jsonMode) {
      final parsed = _tryParseJsonToDraftCopy(showError: true);
      if (parsed == null) return;
      target = parsed;
    } else {
      target = _applyFormToDraftCopy();
    }
    target.updatedAt = DateTime.now();

    await ref
        .read(appDatabaseProvider)
        .upsertStyleProfile(
          StyleProfilesCompanion.insert(
            id: target.id,
            name: target.name,
            payloadJson: target.toJsonString(),
            updatedAt: target.updatedAt,
          ),
        );
    _draft = target;
    if (BuiltInStylePresets.isBuiltInId(target.id)) {
      _isCustomized = true;
    }
    if (mounted) {
      showZmSnackBar(context, '文风档案已保存');
      Navigator.of(context).pop();
    }
  }

  Future<void> _resetBuiltInToDefault() async {
    final spec = BuiltInStylePresets.specById(_draft.id);
    if (spec == null) return;
    final ok = await showZmConfirmDialog(
      context,
      title: '恢复出厂默认？',
      message: '将清空「${spec.name}」的本地修改并恢复为内置精选预设（已绑定此文风的作品保持绑定）。',
      confirmLabel: '恢复默认',
      destructive: true,
    );
    if (!ok) return;
    await ref
        .read(appDatabaseProvider)
        .resetBuiltInStyleOverride(_draft.id);
    if (!mounted) return;
    setState(() {
      _draft = spec.build();
      _isCustomized = false;
      _syncControllersFromDraft();
    });
    showZmSnackBar(context, '已恢复出厂默认');
  }

  @override
  Widget build(BuildContext context) {
    final isBuiltIn = BuiltInStylePresets.isBuiltInId(_draft.id);
    final preview = _currentPreviewProfile();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          preview.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (isBuiltIn && _isCustomized)
            IconButton(
              tooltip: '恢复出厂默认',
              icon: const Icon(Icons.restore_rounded),
              onPressed: _resetBuiltInToDefault,
            ),
          if (widget.onAugment != null)
            IconButton(
              tooltip: '追加样本增量蒸馏',
              icon: const Icon(Icons.add_chart_rounded),
              onPressed: widget.onAugment,
            ),
          FilledButton(onPressed: _save, child: const Text('保存')),
          const SizedBox(width: AppTokens.s3),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(AppTokens.s4),
            children: [
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('表单编辑')),
                        ButtonSegment(value: true, label: Text('完整 JSON（高级）')),
                      ],
                      selected: {_jsonMode},
                      onSelectionChanged: (s) => _switchMode(s.first),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.s3),
              if (_jsonMode)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.s4),
                    child: TextField(
                      controller: _jsonCtrl,
                      minLines: 16,
                      maxLines: 28,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                      decoration: const InputDecoration(
                        labelText: '完整七层文风 JSON（id 已锁定不可改）',
                        alignLabelWithHint: true,
                      ),
                    ),
                  ),
                )
              else
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.s4),
                    child: Column(
                      children: [
                        TextField(
                          controller: _nameCtrl,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: '档案名称'),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _fpCtrl,
                          minLines: 2,
                          maxLines: 5,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '风格指纹小结',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _mustCtrl,
                          minLines: 4,
                          maxLines: 10,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '必遵规则（每行一条）',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _avoidCtrl,
                          minLines: 3,
                          maxLines: 8,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '反面清单（每行一条）',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _antiForbiddenCtrl,
                          minLines: 3,
                          maxLines: 8,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '反AI禁止模式（每行一条）',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _antiCheckCtrl,
                          minLines: 2,
                          maxLines: 6,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '反AI自检清单（每行一条）',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _bannedMovesCtrl,
                          minLines: 2,
                          maxLines: 6,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: '该文风禁用套话（每行一条）',
                            alignLabelWithHint: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: AppTokens.s3),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppTokens.s4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '运行时注入预览（Writing Variant）',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(
                        StyleCardRenderer.render(
                          preview,
                          StyleCardVariant.writing,
                        ),
                        style: const TextStyle(fontSize: 12.5, height: 1.55),
                      ),
                    ],
                  ),
                ),
              ),
              if (_draft.corrections.isNotEmpty) ...[
                const SizedBox(height: AppTokens.s3),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.s4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '增量修正日志（最近 ${_draft.corrections.length} 条）',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        for (final c in _draft.corrections.reversed.take(10))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '• ${c.field}: 「${c.before}」→「${c.after}」（${c.reason}）',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
