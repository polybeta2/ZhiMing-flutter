import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhiming/core/database/app_database.dart';
import 'package:zhiming/core/database/novel_repository.dart';
import 'package:zhiming/core/prompts/prompt_library.dart';
import 'package:zhiming/core/prompts/prompt_templates.dart';
import 'package:zhiming/domain/creation/creation_session_engine.dart';
import 'package:zhiming/domain/models/blueprint_models.dart';
import 'package:zhiming/domain/writing/assistant_patch.dart';
import 'package:zhiming/features/assistant/blueprint_review_card.dart';
import 'package:zhiming/features/outline/outline_and_foreshadow_view.dart';

void main() {
  group('CreationSessionEngine & Blueprint tolerant decoding', () {
    test('handles string-array conflict_ladder & full 5-phase replay into DB', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = NovelRepository(db);
      final novelId = await repo.createCreationNovel(
        title: '临时',
        brief: '雾港邮差发现三年前的自己寄来的密信',
      );

      final engine = CreationSessionEngine(
        CreationSessionState(brief: '雾港邮差发现三年前的自己寄来的密信'),
      );

      // 1) Clarify enough=true -> auto requestStructure
      final c1 = engine.settle(
        kind: CreationStreamKind.clarify,
        raw: '{"enough": true, "reason": "ok", "questions": []}',
      );
      expect(c1.nextStep, CreationNextStep.requestStructure);

      // 2) Structure proposal
      final s1 = engine.settle(
        kind: CreationStreamKind.structure,
        raw: '{"concept":"悬疑长篇","volumes":[{"name":"第一卷：雾起","chapter_count":2}]}',
      );
      expect(s1.error, isNull);
      expect(engine.state.phase, CreationPhase.proposing);

      // 3) Foundation with string-array conflict_ladder (v2.1.2 regression)
      final f1 = engine.settle(
        kind: CreationStreamKind.foundation,
        raw: '''{
          "title_suggestion": "雾港来信",
          "theme": "悬疑推理",
          "synopsis": "雾港邮差追查密信",
          "perspective": "第三人称限知",
          "style_guide": "冷峻白描",
          "characters": [{"name":"沈屿","role":"主角","personality":"克制","goal":"找回记忆"}],
          "worldbuilding": [{"category":"地点","name":"雾港","content":"常年浓雾"}],
          "volumes": [{
            "name": "第一卷：雾起",
            "conflict_ladder": ["港口封锁", "真凶冒充"],
            "chapters": [{"title":"番外"},{"title":"番外"}]
          }]
        }''',
      );
      expect(f1.error, isNull);
      expect(engine.state.phase, CreationPhase.blueprintReady);
      expect(engine.state.blueprint!.volumes.first.conflictLadder!.length, 2);

      // 4) Volume batch with decorated name variation (v2.6.1 fuzzy match)
      final v1 = engine.settle(
        kind: CreationStreamKind.volumeBatch,
        raw: '[{"name":"第一卷 雾起","outline":"主角在浓雾中拆开第一封信","emotion_arc":["压抑","反转"]}]',
      );
      expect(v1.error, isNull);
      expect(engine.outlineProgress.volumeDone, 1);

      // 5) Chapter batch with duplicate chapter titles consumes sequentially
      final ch1 = engine.settle(
        kind: CreationStreamKind.chapterBatch,
        raw: '''[
          {"title":"「番外」","detailed_outline":"第一段番外细纲","scene_cards":[{"goal":"拆信","obstacle":"封蜡","hook":"指纹"}]},
          {"title":"番外","detailed_outline":"第二段番外细纲"}
        ]''',
      );
      expect(ch1.error, isNull);
      expect(engine.outlineProgress.outlineDone, 2);

      // 6) Persist to Drift DB
      await CreationSessionEngine.persistBlueprintToDb(
        db: db,
        novelId: novelId,
        blueprint: engine.state.blueprint!,
      );
      final bundle = (await repo.loadBundle(novelId))!;
      expect(bundle.novel.title, '雾港来信');
      expect(bundle.characters.single.name, '沈屿');
      expect(bundle.volumes.single.chapters.length, 2);
      expect(bundle.volumes.single.chapters[0].chapter.detailedOutline, '第一段番外细纲');
      expect(bundle.volumes.single.chapters[1].chapter.detailedOutline, '第二段番外细纲');
    });

    test('fuzzyMatchIndex skips ambiguous substring matches', () {
      expect(
        CreationSessionEngine.fuzzyMatchIndex(['第1章 雾起', '第2章 雾起再临'], '雾起'),
        isNull,
      );
      expect(
        CreationSessionEngine.fuzzyMatchIndex(['第一卷：雾起', '第二卷：海沉'], '雾起'),
        0,
      );
    });

    test('batch matching strips ordinal prefixes, falls back positionally on title drift, and reports partial returns', () {
      final chapters = [
        BlueprintChapter(title: '初入副本'),
        BlueprintChapter(title: '规则漏洞'),
        BlueprintChapter(title: '碎裂的规则'),
        BlueprintChapter(title: '龙娘与法阵'),
      ];
      final engine = CreationSessionEngine(
        CreationSessionState(
          chaptersPerBatch: 4,
          blueprint: NovelBlueprint(
            titleSuggestion: '测试长篇',
            volumes: [BlueprintVolume(name: '第一卷：开篇', chapters: chapters)],
          ),
        ),
      );
      final targets = engine.pendingChapters(4);
      expect(targets, ['初入副本', '规则漏洞', '碎裂的规则', '龙娘与法阵']);

      // Model adds "第N章" prefix on #3 and completely drifts title on #4
      final res1 = engine.settle(
        kind: CreationStreamKind.chapterBatch,
        expectedTargets: targets,
        raw: '''[
          {"title": "初入副本", "detailed_outline": "细纲1"},
          {"title": "规则漏洞", "detailed_outline": "细纲2"},
          {"title": "第3章：碎裂的规则", "detailed_outline": "细纲3"},
          {"title": "封印之下的秘密", "detailed_outline": "细纲4"}
        ]''',
      );
      expect(res1.error, isNull);
      expect(engine.outlineProgress.outlineDone, 4);
      expect(chapters[2].title, '碎裂的规则');
      expect(chapters[2].detailedOutline, '细纲3');
      expect(chapters[3].title, '龙娘与法阵');
      expect(chapters[3].detailedOutline, '细纲4');

      // Partial return (3 of 4) alerts user and keeps 4th chapter pending
      final partialEngine = CreationSessionEngine(
        CreationSessionState(
          chaptersPerBatch: 4,
          blueprint: NovelBlueprint(
            volumes: [
              BlueprintVolume(
                name: '第一卷',
                chapters: [
                  BlueprintChapter(title: '甲'),
                  BlueprintChapter(title: '乙'),
                  BlueprintChapter(title: '丙'),
                  BlueprintChapter(title: '丁'),
                ],
              ),
            ],
          ),
        ),
      );
      final partialTargets = partialEngine.pendingChapters(4);
      final partialRes = partialEngine.settle(
        kind: CreationStreamKind.chapterBatch,
        expectedTargets: partialTargets,
        raw: '''[
          {"title": "甲", "detailed_outline": "A"},
          {"title": "乙", "detailed_outline": "B"},
          {"title": "丙", "detailed_outline": "C"}
        ]''',
      );
      expect(partialRes.message, contains('本批请求 4 章、实收 3 章'));
      expect(partialEngine.pendingChapters(4), ['丁']);
    });

    test('volumeBatch & chapterBatch preserve append-only full history and system KV prefix stability', () {
      const lib = PromptLibraryState();
      final chapters = [
        for (var i = 1; i <= 12; i++) BlueprintChapter(title: '第$i天事件$i'),
      ];
      final bp = NovelBlueprint(
        titleSuggestion: '惊悚长篇',
        synopsis: '程序员发现规则漏洞的故事',
        styleGuide: '轻松吐槽反差感',
        characters: [
          BlueprintCharacter(name: '林安', role: '主角', personality: '冷静吐槽', goal: '活着'),
          BlueprintCharacter(name: '老周', role: '常驻配角', personality: '精明情报贩子', goal: '赚钱'),
        ],
        worldbuilding: [
          BlueprintWorld(category: '货币', name: '诡币', content: '副本通用结算货币'),
        ],
        volumes: [
          BlueprintVolume(
            name: '第一卷：BUG刷级',
            outline: '林安利用空指针卡死在S级副本里满级。',
            chapters: chapters.sublist(0, 8),
          ),
          BlueprintVolume(
            name: '第二卷：初遇渊璃',
            outline: '林安深入秘境解开蓝衣龙娘渊璃的封印。',
            chapters: chapters.sublist(8),
          ),
        ],
      );
      final engine = CreationSessionEngine(
        CreationSessionState(chaptersPerBatch: 4, blueprint: bp),
      );

      // Fill batches 1 (ch 1..4) and 2 (ch 5..8), introducing a new_character mid-batch!
      engine.settle(
        kind: CreationStreamKind.chapterBatch,
        expectedTargets: engine.pendingChapters(4),
        raw: '''[
          ${[for (var i = 1; i <= 4; i++) '{"title":"第$i天事件$i","detailed_outline":"详细大纲内容_$i"}'].join(',')}
        ]''',
      );
      final batch2Targets = engine.pendingChapters(4);
      final batch2Msgs = PromptTemplates.creationChapterBatch(
        library: lib,
        staticContext: engine.staticBatchContext(
          includeFullVolumeOutlines: true,
          excludeAddedInPhase: 'chapterBatch',
        ),
        context: engine.dynamicChapterBatchContext(batch2Targets),
        targets: batch2Targets,
      );

      engine.settle(
        kind: CreationStreamKind.chapterBatch,
        expectedTargets: batch2Targets,
        raw: '''[
          ${[for (var i = 5; i <= 8; i++) '{"title":"第$i天事件$i","detailed_outline":"详细大纲内容_$i"${i == 5 ? ',"new_characters":[{"name":"黑猫老板","role":"常驻配角","personality":"贪财","goal":"收古董"}]' : ''}}'].join(',')}
        ]''',
      );
      expect(bp.characters.any((c) => c.name == '黑猫老板'), isTrue);

      final batch3Targets = engine.pendingChapters(4);
      final batch3Msgs = PromptTemplates.creationChapterBatch(
        library: lib,
        staticContext: engine.staticBatchContext(
          includeFullVolumeOutlines: true,
          excludeAddedInPhase: 'chapterBatch',
        ),
        context: engine.dynamicChapterBatchContext(batch3Targets),
        targets: batch3Targets,
      );

      // System message is 100% byte-identical even though 黑猫老板 was added mid-loop!
      expect(batch3Msgs[0].content, equals(batch2Msgs[0].content));
      expect(batch3Msgs[0].content, contains('【全书完整卷纲（全量）】'));
      expect(batch3Msgs[0].content, contains('林安利用空指针卡死在S级副本里满级。'));

      // ALL 8 prior chapters (not just last 5!) are present in batch3 user message
      for (var i = 1; i <= 8; i++) {
        expect(batch3Msgs[1].content, contains('详细大纲内容_$i'));
      }
      // Append-only prefix stability: batch3 user starts byte-for-byte with batch2's history prefix
      final batch2HistoryEnd = batch2Msgs[1].content.indexOf('\n\n【后续章节】');
      final batch2HistoryPrefix = batch2Msgs[1].content.substring(0, batch2HistoryEnd);
      expect(batch3Msgs[1].content.startsWith(batch2HistoryPrefix), isTrue);

      // Block-aligned cap omits oldest blocks of 20 chapters when exceeding maxHistoryChars
      final hugeEntries = [
        for (var i = 1; i <= 45; i++) '- [卷1] 第$i章：${'甲' * 100}',
      ];
      final trimmed41 = CreationSessionEngine.renderAppendOnlyHistoryBlock(
        header: '【已完成章细纲（全量按序，供前情承接与全书一致性对齐）】',
        entries: hugeEntries.sublist(0, 41),
        maxChars: 2800,
        blockSize: 20,
      );
      final trimmed42 = CreationSessionEngine.renderAppendOnlyHistoryBlock(
        header: '【已完成章细纲（全量按序，供前情承接与全书一致性对齐）】',
        entries: hugeEntries.sublist(0, 42),
        maxChars: 2800,
        blockSize: 20,
      );
      expect(trimmed42.startsWith(trimmed41), isTrue);
      expect(trimmed41, contains('省略最早 20 条'));
    });

    test('persistBlueprintToDb writes role & smart isSceneRelevant (core=true, supporting=false)', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = NovelRepository(db);
      final novelId = await repo.createCreationNovel(title: '群像', brief: '测试');
      final bp = NovelBlueprint(
        titleSuggestion: '群像测试',
        characters: [
          BlueprintCharacter(name: '林安', role: '主角'),
          BlueprintCharacter(name: '渊璃', role: '女主'),
          BlueprintCharacter(name: '老周', role: '常驻配角'),
          BlueprintCharacter(name: '诡异执事', role: '单元反派'),
        ],
        volumes: [
          BlueprintVolume(name: '第一卷', chapters: [BlueprintChapter(title: '第一章')]),
        ],
      );
      await CreationSessionEngine.persistBlueprintToDb(
        db: db,
        novelId: novelId,
        blueprint: bp,
      );
      final saved = await db.getCharacters(novelId);
      final byName = {for (final c in saved) c.name: c};
      expect(byName['林安']!.role, '主角');
      expect(byName['林安']!.isSceneRelevant, isTrue);
      expect(byName['渊璃']!.isSceneRelevant, isTrue);
      expect(byName['老周']!.role, '常驻配角');
      expect(byName['老周']!.isSceneRelevant, isFalse);
      expect(byName['诡异执事']!.isSceneRelevant, isFalse);
    });

    test('buildBatchChapterOutlinePromptParts preserves all completed outlines & full volume outlines', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = NovelRepository(db);
      final novelId = await repo.createBlankNovel(title: '测试书');
      final vol = (await db.getVolumes(novelId)).first;
      await repo.updateVolumeOutline(novelId: novelId, volumeId: vol.id, outline: '卷一完整卷纲');
      final firstCh = (await db.getChaptersByVolume(vol.id)).first;
      await repo.updateChapterOutline(
        novelId: novelId,
        chapterId: firstCh.id,
        detailedOutline: '第1章完整细纲内容',
      );
      for (var i = 2; i <= 9; i++) {
        await repo.addChapter(novelId, vol.id, title: '第$i章');
      }
      final chs = await db.getChaptersByVolume(vol.id);
      for (var i = 1; i < 8; i++) {
        await repo.updateChapterOutline(
          novelId: novelId,
          chapterId: chs[i].id,
          detailedOutline: '第${i + 1}章完整细纲内容',
        );
      }
      final bundle = (await repo.loadBundle(novelId))!;
      final parts = buildBatchChapterOutlinePromptParts(
        bundle: bundle,
        volumeBundle: bundle.volumes.first,
        targetTitles: const ['第9章', '第10章'],
      );
      expect(parts.staticContext, contains('【全书完整卷纲（全量）】'));
      expect(parts.staticContext, contains('卷一完整卷纲'));
      for (var i = 1; i <= 8; i++) {
        expect(parts.userContext, contains('第$i章完整细纲内容'));
      }
      expect(parts.userContext, contains('共 2 章'));
    });

    testWidgets('BlueprintActionPanel binds dropdown to volumesPerBatch during volume stage and switches to chaptersPerBatch', (tester) async {
      var volBatch = 3;
      var chBatch = 4;
      final state = CreationSessionState(
        phase: CreationPhase.outlining,
        volumesPerBatch: volBatch,
        chaptersPerBatch: chBatch,
        blueprint: NovelBlueprint(
          titleSuggestion: '测试作品',
          volumes: [
            BlueprintVolume(name: '卷1', outline: '已有'),
            BlueprintVolume(name: '卷2'),
            BlueprintVolume(name: '卷3'),
          ],
        ),
      );
      final engine = CreationSessionEngine(state);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => BlueprintActionPanel(
                state: state,
                progress: engine.outlineProgress,
                busy: false,
                onGenerateVolumeBatch: () {},
                onGenerateChapterBatch: () {},
                onGenerateChapterNames: (_) {},
                onToggleAutoContinue: (_) {},
                onVolumesPerBatchChanged: (v) => setState(() {
                  volBatch = v;
                  state.volumesPerBatch = v;
                }),
                onChaptersPerBatchChanged: (v) => setState(() {
                  chBatch = v;
                  state.chaptersPerBatch = v;
                }),
                onEditBlueprint: () {},
                onConfirmPersist: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('3 卷/批'), findsOneWidget);
      expect(find.text('4 章/批'), findsNothing);
      expect(find.text('生成卷纲（每批 3 卷，剩 2）'), findsOneWidget);

      await tester.tap(find.text('3 卷/批'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('4 卷/批').last);
      await tester.pumpAndSettle();

      expect(volBatch, 4);
      expect(find.text('生成卷纲（每批 4 卷，剩 2）'), findsOneWidget);

      // Complete volumes and verify panel switches to chapter batch mode
      state.blueprint!.volumes[1].outline = '卷2';
      state.blueprint!.volumes[2].outline = '卷3';
      state.blueprint!.volumes[0].chapters = [BlueprintChapter(title: '第1章')];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlueprintActionPanel(
              state: state,
              progress: engine.outlineProgress,
              busy: false,
              onGenerateVolumeBatch: () {},
              onGenerateChapterBatch: () {},
              onGenerateChapterNames: (_) {},
              onToggleAutoContinue: (_) {},
              onVolumesPerBatchChanged: (_) {},
              onChaptersPerBatchChanged: (_) {},
              onEditBlueprint: () {},
              onConfirmPersist: () {},
            ),
          ),
        ),
      );
      expect(find.text('4 章/批'), findsOneWidget);
      expect(find.text('生成细纲（每批 4 章，剩 1）'), findsOneWidget);
    });
  });

  group('AssistantPatch extract & apply', () {
    test('extracts fenced zm-patch and applies character, world, rename & scene cards', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = NovelRepository(db);
      final novelId = await repo.createBlankNovel(title: '原名');
      final vol = (await db.getVolumes(novelId)).first;
      final ch = (await db.getChaptersByVolume(vol.id)).first;
      await db.upsertCharacter(
        CharactersCompanion.insert(id: 'c1', novelId: novelId, name: '沈屿'),
      );

      const reply = '''好的，我建议调整沈屿的目标并新增场景卡。
```zm-patch
{
  "summary": "更新沈屿状态并重命名章节",
  "character_updates": [{"find":"沈屿","set":{"currentGoal":"查清灯塔真相","isSceneRelevant":"true"}}],
  "character_adds": [{"name":"林澈","personality":"机警"}],
  "world_upserts": [{"category":"地点","name":"老纸坊","content":"城南废弃作坊"}],
  "chapter_renames": [{"find":"第一卷/第一章","to":"雾港来信"}],
  "scene_cards": [{"chapter":"第一章","add":[{"goal":"取信","obstacle":"暴雨","hook":"署名"}]}]
}
```''';

      final extracted = AssistantPatch.extract(reply);
      expect(extracted.patch, isNotNull);
      expect(extracted.cleanedText, '好的，我建议调整沈屿的目标并新增场景卡。');

      final bundle = (await repo.loadBundle(novelId))!;
      final desc = extracted.patch!.describe(bundle);
      expect(desc.length, 5);

      final res = await extracted.patch!.applyToDb(db: db, bundle: bundle);
      expect(res.every((l) => l.startsWith('✅')), isTrue);

      final updated = (await repo.loadBundle(novelId))!;
      expect(
        updated.characters.firstWhere((c) => c.name == '沈屿').currentGoal,
        '查清灯塔真相',
      );
      expect(updated.characters.any((c) => c.name == '林澈'), isTrue);
      expect(updated.worldEntries.single.name, '老纸坊');
      expect((await db.getChapter(ch.id))!.title, '雾港来信');
      expect(updated.allChaptersInOrder.single.sceneCards.single.hook, '署名');
    });

    test('persists blueprint relations and volume/chapter new_relations into CharacterRelations table', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = NovelRepository(db);
      final novelId = await repo.createCreationNovel(
        title: '关系网测试',
        brief: '惊悚副本双女主互动',
      );

      final engine = CreationSessionEngine(
        CreationSessionState(brief: '惊悚副本双女主互动'),
      );
      engine.settle(
        kind: CreationStreamKind.foundation,
        raw: '''{
          "title_suggestion": "刷满千次S级副本后",
          "theme": "惊悚日常",
          "synopsis": "男主卡bug满级后解封龙娘并与吸血鬼萝莉同行。",
          "perspective": "第三人称",
          "style_guide": "轻松自然",
          "characters": [
            {"name": "林安", "role": "主角"},
            {"name": "渊璃", "role": "女主"},
            {"name": "绛夜", "role": "女二"}
          ],
          "relations": [
            {"source": "林安", "target": "渊璃", "relation_type": "盟友", "label": "平等契约", "description": "解封后签约", "strength": 5, "line": "明线"},
            {"source": "林安", "target": "林安", "relation_type": "未知", "label": "自环应跳过"},
            {"source": "林安", "target": "不存在的角色", "relation_type": "敌对", "label": "未知人物应跳过"}
          ],
          "volumes": [
            {
              "name": "第一卷：雾海",
              "chapters": [{"title": "第一章"}, {"title": "第二章"}]
            }
          ]
        }''',
      );

      engine.settle(
        kind: CreationStreamKind.volumeBatch,
        expectedTargets: const ['第一卷：雾海'],
        raw: '''[{
          "name": "第一卷：雾海",
          "outline": "寻找分裂体绛夜并破除误会。",
          "new_characters": [{"name": "周正", "role": "常驻配角"}],
          "new_relations": [
            {"source": "渊璃", "target": "绛夜", "relation_type": "亲友", "label": "同源姐妹", "line": "暗线", "strength": 5}
          ]
        }]''',
      );

      engine.settle(
        kind: CreationStreamKind.chapterBatch,
        expectedTargets: const ['第一章', '第二章'],
        raw: '''[
          {
            "title": "第一章",
            "detailed_outline": "林安切磋压制绛夜。",
            "new_relations": [
              {"source": "林安", "target": "绛夜", "relation_type": "合作互助", "label": "同队伙伴", "line": "明线", "strength": 4}
            ]
          },
          {
            "title": "第二章",
            "detailed_outline": "周正提供副本情报。",
            "new_relations": [
              {"source": "林安", "target": "周正", "relation_type": "盟友", "label": "线人", "line": "明线", "strength": 3}
            ]
          }
        ]''',
      );

      await CreationSessionEngine.persistBlueprintToDb(
        db: db,
        novelId: novelId,
        blueprint: engine.state.blueprint!,
      );

      final rels = await db.getCharacterRelations(novelId);
      expect(rels.length, 4);
      final labels = rels.map((r) => r.label).toSet();
      expect(labels, containsAll(['平等契约', '同源姐妹', '同队伙伴', '线人']));
      final twinRel = rels.firstWhere((r) => r.label == '同源姐妹');
      expect(twinRel.line, '暗线');
      final allyRel = rels.firstWhere((r) => r.label == '同队伙伴');
      expect(allyRel.relationType, '盟友');
    });
  });
}
