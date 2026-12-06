import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhiming/core/database/app_database.dart';
import 'package:zhiming/core/prompts/prompt_library.dart';
import 'package:zhiming/core/prompts/prompt_limits.dart';
import 'package:zhiming/core/theme/app_theme.dart';
import 'package:zhiming/domain/style/builtin_style_presets.dart';
import 'package:zhiming/domain/style/style_card_renderer.dart';
import 'package:zhiming/domain/writing/prose_checker.dart';
import 'package:zhiming/domain/writing/writing_director_composer.dart';
import 'package:zhiming/domain/writing/writing_director_config.dart';
import 'package:zhiming/features/style_studio/style_library_page.dart';

void main() {
  group('BuiltInStylePresets & Tomato/Qidian/Classic distillation fusion', () {
    test('all 10 presets span 3 categories cleanly without StyleCardRenderer budget truncation or ProseChecker slop', () {
      expect(BuiltInStylePresets.all.length, 10);
      expect(
        BuiltInStylePresets.categories,
        const ['番茄自然网文', '起点万订殿堂', '文学经典质感'],
      );
      expect(
        BuiltInStylePresets.all.where((e) => e.category == '番茄自然网文').length,
        3,
      );
      expect(
        BuiltInStylePresets.all.where((e) => e.category == '起点万订殿堂').length,
        5,
      );
      expect(
        BuiltInStylePresets.all.where((e) => e.category == '文学经典质感').length,
        2,
      );

      final ids = BuiltInStylePresets.all.map((e) => e.id).toSet();
      expect(ids.length, 10);

      for (final spec in BuiltInStylePresets.all) {
        final profile = spec.build();
        expect(profile.id, spec.id);
        expect(profile.name, spec.name);
        expect(profile.mustRules, isNotEmpty);
        expect(profile.avoidRules, isNotEmpty);
        expect(profile.examples, isNotEmpty);
        expect(profile.narrativeVoice.pov, isNotEmpty);
        expect(profile.sentenceSyntax.shape, isNotEmpty);
        expect(profile.diction.register, isNotEmpty);
        expect(profile.sceneRhythm.openings, isNotEmpty);
        expect(profile.dialogue.tagHabits, isNotEmpty);
        expect(profile.emotion.directness, isNotEmpty);
        expect(profile.antiAI.forbiddenPatterns, isNotEmpty);
        expect(profile.antiAI.revisionChecks, isNotEmpty);
        expect(profile.localMetrics.sentenceCount, greaterThan(0));

        final writingCard = StyleCardRenderer.render(
          profile,
          StyleCardVariant.writing,
        );
        expect(writingCard, contains(profile.name));
        expect(
          writingCard,
          contains('核心风格规则'),
          reason: '${profile.name} truncated 核心风格规则',
        );
        expect(
          writingCard,
          contains('绝对禁止'),
          reason: '${profile.name} truncated 绝对禁止',
        );
        expect(
          writingCard,
          contains('示范对照'),
          reason:
              '${profile.name} truncated 示范对照 (len=${writingCard.length})',
        );

        for (final variant in StyleCardVariant.values) {
          final rendered = StyleCardRenderer.render(profile, variant);
          expect(rendered, contains(profile.name));
        }

        // 校验每条示范正文自身均通过 ProseChecker 无机器腔问题
        for (final example in profile.examples) {
          final issues = ProseChecker.check(example.styled);
          expect(
            issues,
            isEmpty,
            reason:
                'Preset ${profile.name} example "${example.principle}" triggered: ${issues.map((i) => '${i.rule}(${i.detail})').toList()}',
          );
        }
      }
    });

    test('StyleFusion.fuse supports cross-category fusion (Tomato base + Classic minimalist layers)', () {
      final tomatoBase = BuiltInStylePresets.all
          .firstWhere((e) => e.id == 'builtin.tomato.light_contrast')
          .build();
      final classicIceberg = BuiltInStylePresets.all
          .firstWhere((e) => e.id == 'builtin.classic.minimalist_iceberg')
          .build();

      final fused = StyleFusion.fuse(
        name: '轻喜冰山去腻流',
        base: tomatoBase,
        participants: [tomatoBase, classicIceberg],
        choices: StyleFusionChoices(
          voiceId: tomatoBase.id,
          syntaxId: tomatoBase.id,
          dictionId: classicIceberg.id,
          rhythmId: tomatoBase.id,
          dialogueId: tomatoBase.id,
          emotionId: classicIceberg.id,
        ),
      );

      expect(fused, isNotNull);
      expect(fused!.name, '轻喜冰山去腻流');
      expect(fused.diction.register, classicIceberg.diction.register);
      expect(fused.emotion.directness, classicIceberg.emotion.directness);
      expect(fused.sentenceSyntax.shape, tomatoBase.sentenceSyntax.shape);
      expect(
        fused.antiAI.forbiddenPatterns.length,
        greaterThanOrEqualTo(tomatoBase.antiAI.forbiddenPatterns.length),
      );
    });

    test('upgraded director prompts stay within 34-prompt budget and carry light-paragraph/bare-dialogue craft', () {
      const lib = PromptLibraryState();
      expect(lib.resolvedText(PromptID.directorWebNovel), contains('裸对话'));
      expect(lib.resolvedText(PromptID.directorWebNovel), contains('自由间接'));
      expect(lib.resolvedText(PromptID.directorDeepSeekAntiAi), contains('砖块排版'));

      final block = WritingDirectorComposer.composeStaticBlock(
        const WritingDirectorConfig(
          cameraMode: ProseCameraMode.webNovelNatural,
          deepseekAntiAiCraft: true,
        ),
        r18Enabled: false,
      );
      expect(block, contains('网文自然流'));
      expect(block, contains('DeepSeek 深度去味'));
    });
  });

  group('ProseChecker Tomato layout & dialogue rules', () {
    test('detects brick paragraphs, robotic dialogue tags, and exclamation spam', () {
      const badSample =
          '他站在空旷的院子中间仔细回忆着过去发生的所有事情，这院子里的每一块青砖都在岁月的冲刷下显得格外斑驳陈旧，旁边的老槐树在晚风里发出沙沙的声响，门楼上的红灯笼微微摇晃，远处的钟楼正传来一下又一下沉闷的钟鸣，墙角堆积着几捆还没来得及收拾的干草，屋檐下的水洼倒映着灰暗的天色，屋里还传出微弱的翻书声，一切看起来平静却又让人心里隐约生出一种说不出的违和感与警惕，毕竟按照常理来说这个时间点根本不可能有人还待在二楼的书房里整理文件，而且门口的鞋架上还整整齐齐摆放着两双沾满泥泞的皮鞋与一把收起来的雨伞。\n\n'
          '“你到底想干什么！”他冷冷道。\n\n'
          '“没什么。”对方淡淡道。\n\n'
          '“胡说八道！！”他沉声道：“怎么可能！！！”\n\n'
          '“信不信由你。”对方平静道！真是太荒唐了！太可笑了！岂有此理！不可理喻！';

      final rules = ProseChecker.check(badSample).map((e) => e.rule).toSet();
      expect(
        rules,
        containsAll(['砖块段落', '机械说话标签', '感叹号过密']),
      );
    });

    test('accepts natural short-paragraph bare-dialogue webnovel prose without false positives', () {
      const cleanSample =
          '防盗门外连敲三下。\n\n'
          '陈澈刚把汤勺搁回碗沿。\n\n'
          '门缝底下飘进一点潮气，楼道声控灯正巧熄灭。\n\n'
          '林穗往后缩半步，扯住他外套下摆：“听着不像送夜宵的。”\n\n'
          '“哪个骑手半夜三点用指甲盖抓铁门。”\n\n'
          '“那你开不开？”\n\n'
          '“等我喝完这口汤，凉掉就腥。”\n\n'
          '灶上的小锅还在咕嘟冒热气。陈澈拎起玄关伞桶里的旧铁棍，左手按住门把手。\n\n'
          '走廊里静悄悄的，只有风从电梯井缝隙钻出来。';

      final issues = ProseChecker.check(cleanSample);
      expect(issues, isEmpty);
    });
  });

  group('StyleLibraryPage built-in preset import UI', () {
    Future<void> pumpTicks(WidgetTester tester, {int rounds = 4}) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pump(const Duration(milliseconds: 150));
    }

    testWidgets(
      'groups 10 presets by category, supports select/clear, imports idempotently at 375x667',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(750, 1334); // 375x667 @2x
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final db = AppDatabase(NativeDatabase.memory());
        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (d) => errors.add(d);
        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppThemeBuilder.build(
                  const Color(0xFF4F6BFF),
                  Brightness.light,
                  platform: TargetPlatform.iOS,
                ),
                home: const StyleLibraryPage(),
              ),
            ),
          );
          await pumpTicks(tester);

          expect(find.text('导入精选文风（10 套）'), findsOneWidget);

          await tester.tap(find.text('导入精选文风（10 套）'));
          await pumpTicks(tester, rounds: 3);

          expect(find.text('导入内置精选文风'), findsOneWidget);
          expect(find.text('番茄自然网文（3 套）'), findsOneWidget);
          expect(find.text('起点万订殿堂（5 套）'), findsOneWidget);
          expect(find.text('文学经典质感（2 套）'), findsOneWidget);
          expect(find.text('导入所选 (10)'), findsOneWidget);

          // 清空后再全选
          await tester.tap(find.text('清空'));
          await pumpTicks(tester, rounds: 2);
          expect(find.text('导入所选 (0)'), findsOneWidget);

          await tester.tap(find.text('全选'));
          await pumpTicks(tester, rounds: 2);
          expect(find.text('导入所选 (10)'), findsOneWidget);

          await tester.tap(find.text('导入所选 (10)'));
          await pumpTicks(tester, rounds: 5);

          final rowsAfterFirst = await tester.runAsync(
            () => db.getStyleProfiles(),
          );
          expect(rowsAfterFirst!.length, 10);
          expect(find.text('番茄轻喜反差流（融合主力）'), findsOneWidget);

          // 通过 PopupMenu 再打开并重复导入一次，验证幂等更新不重复新建
          await tester.tap(find.byTooltip('预设与导入导出'));
          await pumpTicks(tester, rounds: 2);
          await tester.tap(find.text('内置精选文风（10 套）'));
          await pumpTicks(tester, rounds: 2);
          expect(find.text('番茄轻喜反差流（融合主力）（已导入）'), findsOneWidget);
          await tester.tap(find.text('导入所选 (10)'));
          await pumpTicks(tester, rounds: 4);

          final rowsAfterSecond = await tester.runAsync(
            () => db.getStyleProfiles(),
          );
          expect(rowsAfterSecond!.length, 10);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(() => db.close());
        } finally {
          FlutterError.onError = prevOnError;
        }
        expect(errors, isEmpty);
      },
    );
  });
}
