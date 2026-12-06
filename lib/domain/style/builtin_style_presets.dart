import 'dart:convert';

import '../../core/database/app_database.dart';
import '../models/style_models.dart';

/// 内置精选文风预设规格（零 Token 开箱即用，支持导入文风库后编辑或按层融合）
class BuiltInStylePresetSpec {
  const BuiltInStylePresetSpec({
    required this.id,
    required this.category,
    required this.name,
    required this.subtitle,
    required this.bestFor,
    required this.build,
  });

  final String id;
  final String category;
  final String name;
  final String subtitle;
  final String bestFor;
  final StyleProfileData Function() build;
}

/// 从高口碑网文语料与文学经典蒸馏融合的 10 套内置精选文风集合（全部示范均为原创改写，不含任何原书人名/剧情）
abstract final class BuiltInStylePresets {
  static const List<String> categories = [
    '番茄自然网文',
    '起点万订殿堂',
    '文学经典质感',
  ];

  static final List<BuiltInStylePresetSpec> all = [
    // ── 一、番茄自然网文（3 套） ──────────────────────────────────────────
    BuiltInStylePresetSpec(
      id: 'builtin.tomato.light_contrast',
      category: '番茄自然网文',
      name: '番茄轻喜反差流（融合主力）',
      subtitle: '轻段呼吸 · 高裸对话 · 诡异/奇幻底色与轻松日常无缝切换',
      bestFor: '诡异副本、无敌流、奇幻/异能轻松日常、反差互怼',
      build: _buildLightContrast,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.tomato.deadpan_irony',
      category: '番茄自然网文',
      name: '番茄冷面吐槽·迪化节奏流',
      subtitle: '冷静理性视角 · 单行自由间接吐槽 · 信息差错位反差',
      bestFor: '智斗/算计、幕后流、迪化反差、克制爽文',
      build: _buildDeadpanIrony,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.tomato.daily_banter',
      category: '番茄自然网文',
      name: '番茄生活拉扯·温情群像流',
      subtitle: '极低感叹号 · 连续裸对白见招拆招 · 烟火气与群像互动',
      bestFor: '都市日常、甜蜜拉扯、轻悬疑温情、群像生活流',
      build: _buildDailyBanter,
    ),

    // ── 二、起点万订殿堂（5 套） ──────────────────────────────────────────
    BuiltInStylePresetSpec(
      id: 'builtin.qidian.youth_cinema',
      category: '起点万订殿堂',
      name: '青春燃情·电影画面流',
      subtitle: '电影蒙太奇分镜 · 废柴吐槽与孤勇燃点瞬间切换',
      bestFor: '都市异能、学院奇幻、青春热血、喜剧外壳下的宿命反差',
      build: _buildYouthCinema,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.qidian.occult_mystery',
      category: '起点万订殿堂',
      name: '诡秘考据·蒸汽悬疑流',
      subtitle: '精密物证考据 · 贴身限知推演 · 渐进式神秘学压迫',
      bestFor: '克苏鲁/蒸汽西幻、序列晋升、悬疑探案、仪式感世界观',
      build: _buildOccultMystery,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.qidian.cold_horror',
      category: '起点万订殿堂',
      name: '规则怪谈·冷硬写实流',
      subtitle: '极低感叹号 · 务实求生逻辑 · 平静短句写硬核规则恐怖',
      bestFor: '中式恐怖、规则怪谈、惊悚副本、冷硬末世生存',
      build: _buildColdHorror,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.qidian.ensemble_banter',
      category: '起点万订殿堂',
      name: '群像机锋·清爽实战流',
      subtitle: '顶级群像声带隔离 · 干净战术实战拆解 · 清爽零油腻抖包袱',
      bestFor: '电竞/竞技、团队副本、悬疑破案、多角色群像轻喜',
      build: _buildEnsembleBanter,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.qidian.epic_chronicle',
      category: '起点万订殿堂',
      name: '洪荒史诗·古韵权谋流',
      subtitle: '大开大合史诗气魄 · 文白交融权谋机锋 · 宏大与烟火并置',
      bestFor: '东方玄幻、仙侠修真、架空历史权谋、苍凉史诗成长',
      build: _buildEpicChronicle,
    ),

    // ── 三、文学经典质感（2 套） ──────────────────────────────────────────
    BuiltInStylePresetSpec(
      id: 'builtin.classic.minimalist_iceberg',
      category: '文学经典质感',
      name: '极简白描·冰山克制流',
      subtitle: '零感叹号 · 纯白描冰山叙事 · 极轻笔触承载极重情绪（融合去腻神卡）',
      bestFor: '现实题材、厚重情感章、或与任意网文档案按层融合压制 AI 浮夸感',
      build: _buildMinimalistIceberg,
    ),
    BuiltInStylePresetSpec(
      id: 'builtin.classic.cool_wit_scifi',
      category: '文学经典质感',
      name: '硬核冷峻·机锋讽刺流',
      subtitle: '冷峻宏大尺度 · 精准锋利奇喻 · 高密度理性思辨与世态机锋',
      bestFor: '硬科幻、智斗群像、讽刺喜剧、高概念社会推演',
      build: _buildCoolWitSciFi,
    ),
  ];

  static final Set<String> _builtInIdSet = {for (final s in all) s.id};

  static bool isBuiltInId(String? id) =>
      id != null && _builtInIdSet.contains(id);

  static BuiltInStylePresetSpec? specById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final s in all) {
      if (s.id == id) return s;
    }
    return null;
  }

  static Set<String> customizedBuiltInIds(List<StyleProfile> dbRows) => {
    for (final r in dbRows)
      if (isBuiltInId(r.id)) r.id,
  };

  static StyleProfileData? _tryParseRow(StyleProfile row) {
    try {
      return StyleProfileData.fromJson(jsonDecode(row.payloadJson));
    } catch (_) {
      return null;
    }
  }

  /// 将数据库已保存的用户自定义文风 + 内置覆写与出厂 10 套内置文风合并：
  /// - 用户新建/蒸馏/融合档案置顶（保留 updatedAt 倒序）；
  /// - 内置文风按分类顺序紧随其后，若有本地覆写行则优先采用覆写版本。
  static List<StyleProfileData> mergeWithDbRows(List<StyleProfile> dbRows) {
    final customProfiles = <StyleProfileData>[];
    final overrideMap = <String, StyleProfileData>{};
    for (final row in dbRows) {
      final parsed = _tryParseRow(row);
      if (parsed == null) continue;
      if (isBuiltInId(row.id)) {
        overrideMap[row.id] = parsed;
      } else {
        customProfiles.add(parsed);
      }
    }
    final builtInProfiles = [
      for (final spec in all) overrideMap[spec.id] ?? spec.build(),
    ];
    return [...customProfiles, ...builtInProfiles];
  }

  /// 按 ID 解析文风档案（优先读取数据库记录或内置覆写，未覆写时回退到出厂内置预设）。
  static StyleProfileData? resolveById(
    String? id,
    List<StyleProfile> dbRows,
  ) {
    if (id == null || id.isEmpty) return null;
    for (final row in dbRows) {
      if (row.id == id) {
        final parsed = _tryParseRow(row);
        if (parsed != null) return parsed;
      }
    }
    return specById(id)?.build();
  }

  static StyleProfileData _buildLightContrast() {
    return StyleProfileData(
      id: 'builtin.tomato.light_contrast',
      name: '番茄轻喜反差流（融合主力）',
      sourceNote: '内置精选预设 · 蒸馏自多部高口碑番茄轻喜反差网文语言机制（原创示范）',
      sampleCharCount: 1800000,
      confidence: 'high',
      fingerprintSummary:
          '轻段高呼吸（均段 22–28 字）配合高比例裸对话，用严肃底色反衬轻松口吻与单行吐槽，节奏干脆不拖沓。',
      tags: ['番茄自然流', '轻喜反差', '高裸对话', '轻段呼吸', 'DeepSeek去味'],
      mustRules: [
        '每个自然段只承载一个动作节拍或一句对白（常见 15–45 字），严禁动辄百字砖块段',
        '双人互怼时优先连续抛出裸对话（独立成段），靠称呼与反问区分别人，少用机械标签',
        '心理活动顺视角另起一行 5–18 字自由间接短评直出，不用「他心中暗道：‘……’」',
        '紧张诡异底色与日常琐碎并置制造反差，用「正经应对+离谱小事」自然出梗',
        '长短句保持约 65% 交替率，动词干脆落地，章末停在具体动作或反问上',
      ],
      avoidRules: [
        '禁止连续三段不带动作切分的播音腔心理剖析或说明文旁白',
        '禁止每句对白后附「淡淡道/冷冷道/眼中闪过一丝/语气里带着几分」等情绪尾巴',
        '禁止「不是……而是……」「不仅……而且……」「仿佛/宛如」堆叠的论文腔与套喻',
        '禁止密集感叹号（！！）或「命运的齿轮/真正的考验」式升华口号',
        '禁止生硬照搬过时网络热梗破坏沉浸感',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第三人称贴身限知（贴近主角当下感知与信息边界）',
        distance: '近距离贴身跟随，偶尔顺视角切出半步做冷幽默短评',
        temperature: '底色偏冷或偏诡，口吻松弛戏谑，冷热反差强烈',
        interiority: '极少大段独白，用 5–18 字自由间接短段点破心理落差',
        cameraHabits: ['先声后人', '道具特写带出烟火气', '大危机后迅速落回吃喝琐事'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '短促主谓句与流畅流水句交替，单个动作节拍独立成行',
        longShortRatio: '中位句长 14 字左右，短句约四成，长短句交替率约 65%',
        punctuationRhythm: '句号干脆落拍，反问与省略号留呼吸，严控感叹号',
        paragraphCadence: '对白独立成段，吐槽短评 1 行收住，复杂动作拆 2–3 轻段',
        signatureMoves: ['先正经铺垫危机再半行日常吐槽泄压', '连甩三句无标签裸对话接球'],
      ),
      diction: StyleDiction(
        register: '现代口语白话为主，夹杂恰当专业/超凡名词形成对冲',
        lexicalFields: ['日常器物', '市井口语', '规则与代价', '即时动作动词'],
        verbHabits: ['抄、拎、撇、敲、拽、塞、蹲', '少用「缓缓/微微+双音节动词」'],
        imageSystems: ['冷暖反差细节（血迹旁的热包子、符阵边滚落的糖纸）'],
        sensoryWeights: '听觉与触觉优先于形容词修饰，少用抽象情绪名词',
        bannedMoves: ['喉结滚动', '倒吸一口凉气', '嘴角勾起三分凉薄', '空气仿佛凝固'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '直接落在人物手上的动作或正在说的话，三行内见物件与意图',
        closings: '在具体动作、新异常或一句反问处利落切断，不做总结陈词',
        actInnerEnvRatio: '动作与对白占七成半，环境白描一两句点睛，心理吐槽点到即止',
        transitions: '靠物件/下一顿饭/敲门声切场，禁用「与此同时/时间一分一秒」',
      ),
      dialogue: StyleDialogue(
        lineLength: '单句对白简短上口，长话拆成对方插话接球',
        subtextLevel: '中等偏高——嘴上吐槽或讲条件，实际试探底线与立场',
        tagHabits: '超过六成连续对话省略标签，必要时只写手部/视线动作代替「说道」',
        silenceAndGesture: '用停筷、翻白眼、退半步、把东西塞回口袋替代情绪形容词',
      ),
      emotion: StyleEmotion(
        directness: '克制外化，拒绝对白尾注与大段抒情',
        preferredCarriers: ['护短的小动作', '嘴硬心软的反差选择', '换话题转移注意'],
        intensityCurve: '高压时刻保持半步松弛，亲近瞬间点到为止后被琐事打断',
        avoidMoves: ['直白喊出感动', '「心中涌起一股暖流」', '强行煽情独白'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '连续两句使用「不是……而是……」「不仅……更是……」逻辑对举',
          '「语气中带着一丝不容置疑」「眼底闪过不易察觉」类情绪尾巴',
          '「顿了顿/抿了抿唇/挑了挑眉」等“x了x”高频套路微动作',
        ],
        revisionChecks: [
          '去掉对白区至少一半「说道」，不看标签也能分清谁在说话',
          '长段按动作换手或视线转移的位置拆开，保留呼吸留白',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 1800000,
        sentenceCount: 72000,
        medianSentenceLength: 14.0,
        shortSentenceRatio: 0.42,
        longSentenceRatio: 0.29,
        alternationRate: 0.65,
        dialogueLineRatio: 0.37,
        dashPer1k: 0.40,
        ellipsisPer1k: 2.40,
        exclamationPer1k: 2.50,
        questionPer1k: 5.50,
      ),
      examples: [
        StyleExample(
          plain:
              '门外传来诡异的敲门声，让陈澈不禁心中一凛。他意识到这不仅是一次试探，还隐藏着难以言喻的恶意。林穗吓得像受惊的小鹿一样抓紧他的衣角，空气仿佛凝固。陈澈深吸一口气，声音中带着一丝笃定说道：“别怕，我会解决的。”',
          styled:
              '防盗门外连响三声，指节刮过铁皮，像指甲盖在抓黑板。\n\n陈澈刚把汤勺搁回碗沿。\n\n门缝底下渗进一股湿冷的铁锈味，走廊声控灯熄灭。\n\n林穗往他身后缩半步，扯住外套下摆：“听着不像送夜宵的。”\n\n“哪个骑手半夜三点用指甲盖抓铁门。”\n\n“那你开不开？”\n\n“先等我喝完这口汤，凉掉就腥。”',
          principle: '删去对举套喻与情绪标签，用轻段白描+连续裸对话+松弛反差定节奏',
        ),
        StyleExample(
          plain:
              '面对强大傀儡散发出的恐怖威压，陈澈却嘴角微微上扬，勾起一抹三分凉薄的弧度，他心里清楚敌人就像一台精密的仪器，实则破绽百出。',
          styled:
              '三米高的铁甲傀儡落定，地面砖缝震出一圈白灰，风压掀翻陈澈的袖口。\n\n阵势挺吓人。\n\n陈澈低头扫过脚尖前半寸宽的裂纹，又看那颗亮红光的头盔。\n\n左肩甲少颗铆钉，走动时嘎吱响。\n\n“就这？”陈澈把糖纸攥进掌心，“这腿脚保养费都没交齐吧。”',
          principle: '用单行自由间接吐槽与具体瑕疵观察替代空泛威压与霸总套话',
        ),
      ],
    );
  }

  static StyleProfileData _buildDeadpanIrony() {
    return StyleProfileData(
      id: 'builtin.tomato.deadpan_irony',
      name: '番茄冷面吐槽·迪化节奏流',
      sourceNote: '内置精选预设 · 蒸馏自冷静吐槽与信息差反差向番茄网文语言机制（原创示范）',
      sampleCharCount: 1500000,
      confidence: 'high',
      fingerprintSummary:
          '高交替率短句配单行冷静判断，靠「当事人随手为之」与「旁观者过度脑补」的信息差制造笑点与爽感。',
      tags: ['冷面吐槽', '信息差反差', '迪化节奏', '高长短交替', '克制爽文'],
      mustRules: [
        '叙事主视角保持实用、冷静、近乎无所谓的评估口吻，少用情绪夸张副词',
        '善用独立成行的 4–16 字冷静补刀句（如「概率不小。」「还是保守。」）掌控吐槽节拍',
        '反差笑点全部建立在信息差上：主角按常识或小算盘行动，旁人却根据结果层层误读',
        '战斗与交涉先算筹码、代价与退路，用物理结果而非吼叫凸显实力',
        '配角拥有独立的求生逻辑与猜疑链，不沦为只会喊“怎么可能”的木偶',
      ],
      avoidRules: [
        '禁止靠旁白自我表扬或剧透「其实主角早已算到一切」来解释爽点',
        '禁止「竟然恐怖如斯」「全自动惊呼」式廉价震惊体',
        '禁止感叹号连发与歇斯底里式台词',
        '禁止长篇堆砌战力设定说明书，必要情报拆进对话试探里带过',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第三人称贴身（或局部双线切换展示旁人脑补视角）',
        distance: '半抽离冷静距离，自带账房/工程师般的务实眼光',
        temperature: '冷面平稳，以正经语气讲离谱结果',
        interiority: '短句推演代替情绪宣泄，算计清楚但留半分荒诞感',
        cameraHabits: ['先拍动作结果再补旁人误解', '小细节证伪宏大猜测'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '中短判断句高频穿插，句末果断收住，偶尔长句拆解因果',
        longShortRatio: '中位句长 15 字，长短句交替率约 68%',
        punctuationRhythm: '极少感叹号，偏爱句号与偶尔破折号转折',
        paragraphCadence: '1–2 句成段为主，关键判断单句成行留冷幽默余味',
        signatureMoves: ['三行客观推理 + 一行离谱结论', '前一句郑重其事，下一行推翻重算'],
      ),
      diction: StyleDiction(
        register: '干练白话混搭少量契约/代价/概率评估词，口语落地极快',
        lexicalFields: ['收益与代价', '概率评估', '日常比喻', '克制动词'],
        verbHabits: ['掂、估、挪、拆、按、撇', '动词直给不加修饰语'],
        imageSystems: ['用菜市场讲价或修水管的逻辑解构高阶危机'],
        sensoryWeights: '视觉轨迹与物理反馈优先，极少嗅味渲染',
        bannedMoves: ['倒吸凉气', '恐怖如斯', '瞳孔剧烈收缩', '宛如神明'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '以实际难题或盘算切入，直接给当前最划算的选择',
        closings: '把主角真实想法和外界流传版本并列留白后切断',
        actInnerEnvRatio: '动作与短句推演六成，对话交锋四成，环境只留影响行动的变量',
        transitions: '直接切到结果或下一站门口，跳过赶路寒暄',
      ),
      dialogue: StyleDialogue(
        lineLength: '短平快交锋，反问多于陈述',
        subtextLevel: '高——各怀鬼胎，表面客套实际都在套对方底牌',
        tagHabits: '说话前给一句看表/收剑/喝水动作即接裸对话，不用「沉吟道」',
        silenceAndGesture: '用一两秒沉默与重新估价的眼神交代脑补切换',
      ),
      emotion: StyleEmotion(
        directness: '极度克制，情绪藏在收益取舍与微小的偏心动作里',
        preferredCarriers: ['嘴上嫌麻烦手却伸过去帮忙', '算完账后默默多留一份备份'],
        intensityCurve: '全程水位稳健，越是别人慌乱时主角越平静',
        avoidMoves: ['大段鸡汤说教', '莫名怒吼', '「心中掀起了惊涛骇浪」'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '「这不仅仅是实力的差距，更是……」式播音解说腔',
          '「所有人都愣住了，随后爆发出……」群演木偶化描写',
          '大段无换行的设定阐释与独白墙',
        ],
        revisionChecks: [
          '检查每处笑点：是否靠信息差自己长出来，而非旁白总结好笑',
          '删掉「淡淡一笑」「不屑地冷哼」，换成具体算盘或反问',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 1500000,
        sentenceCount: 60000,
        medianSentenceLength: 15.0,
        shortSentenceRatio: 0.39,
        longSentenceRatio: 0.30,
        alternationRate: 0.68,
        dialogueLineRatio: 0.33,
        dashPer1k: 1.20,
        ellipsisPer1k: 1.40,
        exclamationPer1k: 2.20,
        questionPer1k: 5.00,
      ),
      examples: [
        StyleExample(
          plain:
              '周衡虽然表面十分平静，但内心其实在飞速计算利弊。他意识到贸然出手不仅会暴露底牌，还可能引来麻烦，于是决定先观察对方意图。',
          styled:
              '动手倒是省事，两秒钟就能把这面石墙连人一起推平。\n\n问题是赔不起公物。\n\n上次修半条街的青石板扣掉三个月津贴，这笔账周衡还记在备忘录第一行。\n\n算了，先听对方把条件开完。',
          principle: '把抽象「权衡利弊」落地为具体肉疼的代价账本与短段吐槽',
        ),
        StyleExample(
          plain:
              '在场众人都被惊人一幕震撼得说不出话，忍不住倒吸一口凉气，心中掀起惊涛骇浪。',
          styled:
              '灰尘落定，祭坛只剩底座半圈青砖。\n\n前排两个黑袍祭司手里还举着没念完的祷文，谁也没敢先翻下一页。\n\n角落记账老头合上名册，把周衡的名字从“待清理外乡人”那一页划掉，改抄进“千万别惹”一栏。',
          principle: '用旁人闭嘴、合本子、改记录的行为代替「倒吸凉气/惊涛骇浪」',
        ),
      ],
    );
  }

  static StyleProfileData _buildDailyBanter() {
    return StyleProfileData(
      id: 'builtin.tomato.daily_banter',
      name: '番茄生活拉扯·温情群像流',
      sourceNote: '内置精选预设 · 蒸馏自高频对话拉扯与生活烟火气网文语言机制（原创示范）',
      sampleCharCount: 1200000,
      confidence: 'high',
      fingerprintSummary:
          '极低感叹号克制水位，靠密而不乱的连续裸对白推拉与生活物件互动营造活人感与群像温度。',
      tags: ['生活拉扯', '高对话密度', '极低感叹', '群像烟火', '活人感'],
      mustRules: [
        '连续对话保持八成以上裸对话，靠称谓习惯、语气词和半截话互相接球区分人物',
        '极度克制感叹号（每千字不超 2 个），亲近、吃醋与斗嘴靠语气顿挫和句号完成',
        '用日常琐事与小物件推进关系（分一半热食、顺手搭外套、抢遥控器、系鞋带）',
        '常驻配角各有生活重心与嘴碎习惯，自然插科打诨并留后续小伏笔',
        '亲密拉扯点到为止后由角色的小别扭接住，拒绝工业糖精',
      ],
      avoidRules: [
        '严禁滥用感叹号或「！！！！」制造伪热闹情绪',
        '严禁强行安插过时网络烂梗与出戏弹幕词',
        '严禁「脸颊泛红」「小鹿乱撞」「宠溺地揉头发」等廉价言情套件',
        '严禁配角沦为只会起哄“嗑到了”的背景板工具人',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第三人称贴身（侧重互动双方微妙的距离变化）',
        distance: '贴近生活现场，像站在客厅门边看几个人拌嘴',
        temperature: '温和有烟火气，玩笑里藏着真正在意',
        interiority: '短促带过一闪念的别扭或犹豫，大部分情绪直接说进嘴硬台词里',
        cameraHabits: ['手部与视线同步动作', '餐桌/走廊/夜路等日常场景切入'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '轻盈短句与自然对话链为主，偶尔带出一句温热白描',
        longShortRatio: '中位句长 13 字，短句占比四成四，对话行占三成半以上',
        punctuationRhythm: '句号、逗号与问号主导，极少感叹号，省略号仅用于词穷',
        paragraphCadence: '一句对白一行，动作穿插一行，节奏轻快顺滑',
        signatureMoves: ['看似讲正事的对话拐弯试探', '嘴上嫌弃手里已把事办妥'],
      ),
      diction: StyleDiction(
        register: '贴近当代年轻人日常聊天语感，松弛自然不文绉绉',
        lexicalFields: ['吃喝起居', '天气灯光', '口头反问', '微动作道具'],
        verbHabits: ['递、盛、掰、晃、蹭、兜、拧', '口语动词为主，不拿大词压节奏'],
        imageSystems: ['便利店暖光、热气、旧钥匙扣、半杯奶茶'],
        sensoryWeights: '温度、触感与小声响优先，营造可感的生活现场',
        bannedMoves: ['宠溺一笑', '小鹿乱撞', '耳根染上一抹绯红', '三分宠溺七分无奈'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '从一件具体小事或拌嘴半句话切入，不先写环境全景',
        closings: '落在轻巧回嘴、顺手小关照或未拆穿的小约定上',
        actInnerEnvRatio: '对话五成、日常动作四成、环境与心念合一占一成',
        transitions: '靠出门买东西、进厨房、电梯开门等自然动线切入',
      ),
      dialogue: StyleDialogue(
        lineLength: '一两句话见招拆招，允许抢话、改口、装傻和翻旧账',
        subtextLevel: '中等——话里有试探与护短，语气轻松不苦大仇深',
        tagHabits: '对话连贯时全程裸对白，换场景或插第三人时补动作锚点',
        silenceAndGesture: '用多夹一筷子菜、把围巾绕半圈替代「温柔地说」',
      ),
      emotion: StyleEmotion(
        directness: '通过日常习惯的偏爱与嘴硬心软自然流露',
        preferredCarriers: ['记得对方不吃的配料', '嘴上说顺路实则绕远', '朋友调侃掩护'],
        intensityCurve: '细水长流中偶尔推高半格，不等腻歪就用俏皮话收住',
        avoidMoves: ['莫名生离死别腔', '「原来这就是心动」旁白注解'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '连续两句以上使用「宠溺地/温柔地/无奈地+动词」做说话标签',
          '「空气中弥漫着暧昧」「心跳漏了一拍」等高频言情套话',
          '靠过时网络烂梗强行搞笑',
        ],
        revisionChecks: [
          '全篇感叹号能用句号或反问号的地方尽量改掉',
          '把「他宠溺地笑了笑」改写成角色手上具体的照料动作',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 1200000,
        sentenceCount: 54000,
        medianSentenceLength: 13.0,
        shortSentenceRatio: 0.44,
        longSentenceRatio: 0.25,
        alternationRate: 0.66,
        dialogueLineRatio: 0.36,
        dashPer1k: 0.15,
        ellipsisPer1k: 1.20,
        exclamationPer1k: 1.80,
        questionPer1k: 4.50,
      ),
      examples: [
        StyleExample(
          plain:
              '看着小满生气，许言无奈地宠溺一笑，轻轻揉她头发，声音温柔得仿佛能滴出水来：“别生气啦！”小满脸颊一红，空气仿佛弥漫着甜蜜气息。',
          styled:
              '小满坐在玄关矮凳上系鞋带，系得死紧，头也没抬。\n\n许言把刚拆封的温豆浆放她手边：“吸管给你插好。”\n\n“我喝凉的也不喝你买的。”\n\n“行，那我拿去厨房冰着，等你气消再喝。”\n\n吸管纸袋捏在她手里哗啦响。小满还是把豆浆拎起，咬住吸管含糊道：“下次出门过十点不回消息，门锁我就改密码。”\n\n“记进备忘录，置顶。”',
          principle: '删去「宠溺一笑/空气甜蜜」与感叹号，改由买豆浆、系鞋带和斗嘴接球写出亲近感',
        ),
        StyleExample(
          plain:
              '老周在旁边看着两人互动，笑着调侃道：“你们俩真是天生一对啊，看得我都快被甜死了！”',
          styled:
              '柜台后的老周把找零推过来，顺手往袋子里多塞两个卤蛋，看都没看他俩。\n\n“要吵出去吵，别堵在扫码口耽误我做生意。”\n\n“周叔你这卤蛋怎么算钱？”\n\n“临期，懒得收。”',
          principle: '让常驻配角按自身烟火气自然接话送东西，不做“嗑糖工具人”',
        ),
      ],
    );
  }

  static StyleProfileData _buildYouthCinema() {
    return StyleProfileData(
      id: 'builtin.qidian.youth_cinema',
      name: '青春燃情·电影画面流',
      sourceNote: '内置精选预设 · 蒸馏自电影分镜调度与废柴孤勇反差向万订名作（原创示范）',
      sampleCharCount: 1920000,
      confidence: 'high',
      fingerprintSummary:
          '高比例声画对位（对话占六成），日常满嘴跑火车自嘲，真到断后时刻一秒切进暴雨光影特写与决绝独白。',
      tags: ['电影蒙太奇', '废柴孤勇反差', '声画对位', '都市幻想', '起点万订'],
      mustRules: [
        '大场景先用远景光影、雨声、霓虹倒影定格电影感，再把镜头切近人物掌心小道具',
        '日常对白允许机灵自嘲、互损跑火车与具体生活琐物比喻（别用玄学抽象词）',
        '燃点或刀点前不做情绪预告：前一拍还在插科打诨，下一拍动作直接越线断后',
        '高光瞬间放慢单帧物理细节（水流顺着袖口滴落、火机火星一明一灭），不直接喊口号',
        '配角哪怕戏份短也要有“个人签名动作”（敲打火机、咬糖棍、擦旧表）',
      ],
      avoidRules: [
        '禁止在燃点时刻使用「他燃起了无尽斗志」「为了守护重要之人」式空洞动漫翻译腔',
        '禁止用华丽无实的四字成语堆叠替代有现代生活质感的画面',
        '禁止在自嘲幽默时生硬贴「他尴尬地摸了摸鼻子」这类水字标签',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第三人称强代入视角（伴随镜头推拉与偶尔冷峻全知定格）',
        distance: '平时贴着主角吐槽自嘲，危机时刻镜头缓缓后拉给足孤绝留白',
        temperature: '前秒吊儿郎当热热闹闹，后秒冷雨夜风刀子般清冽',
        interiority: '用脑内荒诞小剧场掩饰真心，真做决定时往往一句话都没想',
        cameraHabits: ['广角定格雨夜/高架桥', '推近到瞳孔映出的光斑或指间金属微响', '声画反差剪辑'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '日常对话轻快短促，关键定格段拉出一两条带画面光影的绵长句',
        longShortRatio: '中位句长 20 字，长句约四成二，短句约两成七',
        punctuationRhythm: '句号、逗号与适度省略号营造停顿，高光台词单独一行收声',
        paragraphCadence: '对话频密推进，大动作场面拉开电影分镜式短段',
        signatureMoves: ['前面三句搞笑对白，第四行突然把刀按进桌里', '用平凡俗物消解沉重宿命'],
      ),
      diction: StyleDiction(
        register: '现代都市口语融合少年意气与轻微文学性光影词',
        lexicalFields: ['城市夜色', '金属机械', '雨雪灯光', '市井自嘲比喻'],
        verbHabits: ['拧、拽、掠、撞、点烟式停顿', '画面动词优先于心理副词'],
        imageSystems: ['高架桥尾灯、便利店冷气、积水倒影、褪色电影票根'],
        sensoryWeights: '视觉构图与环境白噪音占主导，其次是冷热触感',
        bannedMoves: ['嘴角勾起冷笑', '心中燃起熊熊烈火', '宿命般地交织在一起'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '以电影开场般的局部声响或荒诞小窘境切入，立刻带出搭档互怼',
        closings: '定格在一束远去车灯、半句没说完的玩笑或雨落下的画面上',
        actInnerEnvRatio: '对话占半数，动作与光影画面四成，独白一成留给孤独余味',
        transitions: '采用音效匹配转场（上一场杯子碰响切到下一场警铃大作）',
      ),
      dialogue: StyleDialogue(
        lineLength: '一两句短口语为主，斗嘴时你来我往节奏极快',
        subtextLevel: '高——越是重要的人或离别话，嘴上越往歪处扯玩笑',
        tagHabits: '快节奏插科打诨省略标签；切入转折对白时带一句具体动作（弹灰/拉衣领）',
        silenceAndGesture: '用默默多递一根糖或先一步挡在伞外代替所有煽情台词',
      ),
      emotion: StyleEmotion(
        directness: '极度爱惜面子式的含蓄：平时插科打诨，真拼命时一声不吭',
        preferredCarriers: ['没人看见时的孤单背影', '随手留下的小信物', '明知不值却还是去救'],
        intensityCurve: '平时轻松如情景喜剧，关键场一锤砸透情绪后迅速退回沉默',
        avoidMoves: ['大喊大叫式嘴炮说教', '互相剖白“其实我很在乎你”'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '「他发誓一定要保护她」类直白热血宣言',
          '连续两句「不是……而是……」强行拔高立意',
          '「空气中弥漫着悲伤的气息」等抽象氛围词',
        ],
        revisionChecks: [
          '关键燃点段落是否有一帧具体的声音/光影画面落在实处',
          '角色吐露真心前有没有克制住说教欲，改用玩笑或动作带过',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 1920000,
        sentenceCount: 64000,
        medianSentenceLength: 20.0,
        shortSentenceRatio: 0.27,
        longSentenceRatio: 0.42,
        alternationRate: 0.60,
        dialogueLineRatio: 0.63,
        dashPer1k: 0.07,
        ellipsisPer1k: 3.36,
        exclamationPer1k: 4.20,
        questionPer1k: 6.06,
      ),
      examples: [
        StyleExample(
          plain:
              '暴雨倾盆而下，林风知道自己不是对手，但他想到背后的同伴，内心涌起无尽勇气，大喊着冲向了怪物。',
          styled:
              '积水漫过鞋帮，冰凉刺骨。\n\n“喂，你手里拿的可是把没开封的美工刀。”沈舟在耳机里叹气，“对面站着三吨重的青铜巨兽，你是打算帮它裁快递箱？”\n\n“万一它怕纸割手指呢。”林风把拉链拉到下巴，缩着脖子往前迈步。\n\n探照灯正好扫过高架桥桥洞，湿漉漉的沥青地面泛起碎银一样的水光，映出前方青铜巨兽投下的庞大黑影，以及黑影底下那个单薄得像纸片一样的少年。\n\n“等下警笛响。”他按出亮晃晃的刀片，“记得替我请假。”',
          principle: '用自嘲玩笑、耳机通话和积水灯光分镜承载孤勇，不喊一句热血口号',
        ),
        StyleExample(
          plain:
              '离别时刻终于来临，苏夏眼中含泪，默默看着远去的列车，心里无比失落。',
          styled:
              '站台广播催第二遍检票时，苏夏才把那张揉皱的车票塞进大衣兜里。\n\n“早点滚，省得我每天多买一份煎饼果子。”\n\n“少放薄脆，吃多上火。”\n\n列车滑出雨棚，玻璃窗上的雨痕把车厢里那张笑脸拖成一团模糊的暖黄光斑，几秒后只剩铁轨尽头两盏红灯。',
          principle: '借煎饼果子和车窗光斑的镜头拉远写出离别酸楚，零直白抒情',
        ),
      ],
    );
  }

  static StyleProfileData _buildOccultMystery() {
    return StyleProfileData(
      id: 'builtin.qidian.occult_mystery',
      name: '诡秘考据·蒸汽悬疑流',
      sourceNote: '内置精选预设 · 蒸馏自精密物证考据与贴身限知悬疑向万订名作（原创示范）',
      sampleCharCount: 2450000,
      confidence: 'high',
      fingerprintSummary:
          '极重物价、报纸、煤气灯与仪式道具等实感考据，在严谨贴身推理的日常外壳下逐层渗透不可名状的诡异压迫。',
      tags: ['诡秘考据', '蒸汽悬疑', '贴身限知推理', '仪式感', '起点万订'],
      mustRules: [
        '用具体物象搭建时代与规则实感（油墨报纸、铜币找零、煤气灯阀门、风干草药）',
        '主角内心推演讲究「现象 -> 排查 -> 假设 -> 验证」的严密限知步骤，禁止开全知天眼',
        '保持礼貌体面的日常互动外壳，在茶杯颤动或门牌数字微变等微小异常处埋下寒意',
        '超凡仪式与力量代价必须具体化（材料配比、精神反噬、失控征兆），拒绝挥手放光波',
        '每章通过一张便条、一句偶闻八卦或物品错位推进暗线拼图',
      ],
      avoidRules: [
        '禁止角色毫无前置线索就凭空猜出幕后黑手身份或隐秘真相',
        '禁止直接写「不可名状的恐惧吞噬了他」来替代具体的感官异常细节',
        '禁止忽略身份礼仪、花销琐事与情报交换成本，避免角色活在真空里',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '严格第三人称限知（仅呈现该视角亲眼见、亲耳听与合理联想到的线索）',
        distance: '贴身带理性审视，擅长在心里给所见事物默默标价和归档',
        temperature: '温文冷峻——表面端庄客套，内里时刻盘算风险与真伪',
        interiority: '细密克制的线索交叉核对（内心问句紧贴当下新证词展开）',
        cameraHabits: ['细节物证微距扫视', '从报纸/账单等印刷文本切入世界暗面', '危险后第一时间自检状态'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '复句交代因果与观察细节，紧接简短确凿的判定句收束',
        longShortRatio: '中位句长 24 字，长句近半，搭配约两成短判断句锚定节奏',
        punctuationRhythm: '极少感叹号（约 2/千字），多用句号与问号串联推理链，省略号留悬疑余韵',
        paragraphCadence: '中轻段交替，物证/推演各自独立成段，方便读者跟上逻辑',
        signatureMoves: ['一段平和日常花销账目 + 一句骤然不对劲的物证对比'],
      ),
      diction: StyleDiction(
        register: '典雅克制的书面现代白话，混入礼仪称谓与神秘学/工业时代名词',
        lexicalFields: ['纸墨契约', '钟表气压', '草药灰烬', '市井物价账目'],
        verbHabits: ['折好、捻碎、审视、敲击、收拢', '动作克制讲分寸与掩饰'],
        imageSystems: ['泛黄铅字、灰白雾气、倾斜的秒针、微温蜡封'],
        sensoryWeights: '视觉细微异常、冷热气息与纸张金属触感为主',
        bannedMoves: ['恐怖如斯', '瞬间吓尿', '空气瞬间凝固成冰', '嘴角上扬起神秘弧度'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '常以晨报新闻、账单核对或一次寻常拜访开场，三段内嵌入第一条异常线索',
        closings: '停在一个待验证的猜想、锁抽屉的小动作或刚收到的匿名便条上',
        actInnerEnvRatio: '线索推演与环境物象各占三成，克制对话四成',
        transitions: '靠马车/街灯明暗切换、翻页或时钟敲响自然转场',
      ),
      dialogue: StyleDialogue(
        lineLength: '讲究进退与言外之意，短试探句与克制长句配合使用',
        subtextLevel: '极高——表面寒暄天气与茶叶，实际各自盘算对方阵营与代价',
        tagHabits: '常带轻巧掩饰动作（「端起瓷杯掩住半张脸」「合上手杖」），少用情绪直写',
        silenceAndGesture: '用多停半秒才接话、反复摩挲一枚旧硬币表示心头疑窦起波澜',
      ),
      emotion: StyleEmotion(
        directness: '高度自律自持，恐惧与悲伤只化为更谨慎的掩饰动作与无声叹息',
        preferredCarriers: ['多看一眼某枚遗物', '独自在账本旁多写一笔匿名捐赠', '事后默默洗手检查'],
        intensityCurve: '全程如深水暗流，越靠近真相越冷静收敛',
        avoidMoves: ['崩溃大哭', '情绪失控咆哮', '「心中掀起了轩然大波」'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '无前置线索的机械降神推理（「他突然灵光一闪想通了全貌」）',
          '滥用「难以言喻」「仿佛坠入冰窟」代替具体的嗅觉/视觉异常',
          '「露出了一丝深不可测的微笑」式套话标签',
        ],
        revisionChecks: [
          '核对线索公平性：主角得出的每一个结论是否在前面至少出现过物理蛛丝马迹',
          '检查时代/场景物象：是否用具体器物、物价与礼仪撑起了可信的生活质感',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 2450000,
        sentenceCount: 78000,
        medianSentenceLength: 24.0,
        shortSentenceRatio: 0.19,
        longSentenceRatio: 0.48,
        alternationRate: 0.57,
        dialogueLineRatio: 0.48,
        dashPer1k: 0.17,
        ellipsisPer1k: 5.17,
        exclamationPer1k: 2.03,
        questionPer1k: 3.83,
      ),
      examples: [
        StyleExample(
          plain:
              '陆屿回到屋里发现桌上多了一封奇怪的信，瞬间吓了一跳，心里觉得这事绝对不简单，一定有人在暗中监视自己。',
          styled:
              '黄铜钥匙拧动锁芯时比早上松半分。\n\n陆屿没立刻推门，先低头看门槛内侧——昨夜撒的半撮烟灰已经被鞋底边缘蹭散。\n\n煤气壁灯还维持着极小的蓝焰，红木书桌正中静静躺着一张对折米黄信笺，火漆印按着一枚反写的罗盘。\n\n他取下礼帽搁上衣架，没有伸手碰信纸，而是先拿过桌面那支备用钢笔挑开一角。\n\n信封背面干爽，墨迹却还没透出纸背。送信人离开不超过二十分钟。',
          principle: '用锁芯手感、烟灰鞋印、挑信动作与墨迹干湿写出职业侦探/超凡者的限知警惕',
        ),
        StyleExample(
          plain:
              '老管家露出神秘莫测的表情说道：“这件古董很危险，我不能告诉你为什么。”',
          styled:
              '老管家接过铜币找零时，指节在黄铜烛台边刻意停顿半秒，目光顺着袖口缩回去。\n\n“先生若只是问街角那间旧钟表铺，我劝您选在午后两点之前路过。”他把找零放回银托盘，声音平稳得像在报今日菜单，“过了那个钟点，店里的挂钟只走逆时针，看久头晕。”\n\n这算提醒，还是逐客？陆屿往托盘多放一枚便士：“多谢。只是我的表恰好快五分钟，兴许该去对一对。”',
          principle: '将神秘警告包进管家的日常体面口吻与硬币试探里，不直白扮高深',
        ),
      ],
    );
  }

  static StyleProfileData _buildColdHorror() {
    return StyleProfileData(
      id: 'builtin.qidian.cold_horror',
      name: '规则怪谈·冷硬写实流',
      sourceNote: '内置精选预设 · 蒸馏自冷硬规则恐怖与务实生存流万订名作（原创示范）',
      sampleCharCount: 4870000,
      confidence: 'high',
      fingerprintSummary:
          '极低感叹号（< 1/千字）搭配冷静直白的规则排查与物理筹备，用“正常到反常的日常口吻”写透骨规则恐怖。',
      tags: ['规则怪谈', '冷硬写实', '零惊呼', '务实生存', '起点万订'],
      mustRules: [
        '越是致命恐怖的场景，行文越平静克制：用汇报事实的短句写下反常物理现象',
        '主角面对诡异事件第一反应是核对规则边界、计算生存代价与准备硬质道具，不圣母也不乱吼',
        '严格压低感叹号（整章不超过一两个），用短促句号与空白换行制造窒息停顿感',
        '反派与灵异体按死规则、杀人规律行动，绝不靠反派话多送人头推进剧情',
        '保留极端底线下的微弱人情——往往是一句实用提醒、一把顺手递过的手电或没扣的费用',
      ],
      avoidRules: [
        '禁止连续惊呼「怎么可能！这是什么怪物！」和滥用感叹号',
        '禁止「吓得双腿发软」「毛骨悚然到极点」等空泛恐惧形容词，改为感官错位事实',
        '禁止主角突然停下来讲长篇大论说教或无端嘲讽敌人',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第三人称冷静贴身（像冷静记录故障日志与现场风险）',
        distance: '贴身却情感抽离，对人性与风险极度务实',
        temperature: '冰冷硬朗，偶尔透出极细微的世俗人情底线',
        interiority: '以条件分支式盘算为主（「如果门外站的是……那么三秒后就得……」）',
        cameraHabits: ['紧盯门缝、镜面、时钟与灯光异常变化', '动作前先确认退路与计时'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '短句定锚 + 因果链拆解，节奏紧贴生死倒计时',
        longShortRatio: '中位句长 18 字，短句约三成，长短句交替率约 65%',
        punctuationRhythm: '句号极多，问号用于排查疑点，感叹号几乎绝迹',
        paragraphCadence: '极轻短段（均段 23–30 字），关键危险发现独立成一行',
        signatureMoves: ['先交代平平无奇的日常细节，紧接一句违背常识的冷事实'],
      ),
      diction: StyleDiction(
        register: '极简实用大白话，混杂建筑空间、时间刻度与工具器械名词',
        lexicalFields: ['门窗锁具', '光源电量', '血迹锈斑', '时间误差'],
        verbHabits: ['摁住、抵死、熄灭、拧开、盯住、后退', '干脆利落不带花哨修辞'],
        imageSystems: ['熄灭的楼道灯、多出一层的电梯按键、湿漉漉的墙纸'],
        sensoryWeights: '空间错位与光暗声音变化优先，极少嗅味滥写',
        bannedMoves: ['恐怖如斯', '倒吸一口冷气', '灵魂都在颤栗', '死一般的寂静'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '直接从一件准备道具的动作或突然多出的异常计数开始',
        closings: '停在规则触发前的最后半秒、手机屏幕闪烁或门锁异响上',
        actInnerEnvRatio: '排查行动五成，异常环境细节三成，务实对白两成',
        transitions: '以时间刻度或楼层/区域推进切场，绝不拖泥带水',
      ),
      dialogue: StyleDialogue(
        lineLength: '简短直接，废话越少越真实，关键时刻一句顶十句',
        subtextLevel: '中等偏冷——各人盘算各自活命筹码，讨价还价干脆直白',
        tagHabits: '说话后直接跟拿工具或看表动作，拒绝花哨情绪修饰',
        silenceAndGesture: '用直接挂断电话、把门反锁或拎起背包代表决定',
      ),
      emotion: StyleEmotion(
        directness: '几乎不直接描写恐惧二字，全靠身体本能、冷汗与退路确认体现压力',
        preferredCarriers: ['反复确认秒表与电量', '嘴上说讲条件却提前把人推出安全线'],
        intensityCurve: '全程绷紧而平稳，绝不靠歇斯底里拔高音量',
        avoidMoves: ['大段回忆煽情', '高喊“我绝不屈服”', '痛哭流涕式拖戏'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '「令人窒息的恐怖感」「绝望如潮水般涌来」等空洞恐吓词',
          '高频感叹号与问号串联喊麦',
          '主角对规则灵异长篇输出嘴炮',
        ],
        revisionChecks: [
          '删掉文本里所有的「可怕」「恐怖」「诡异」，看只靠事实陈述是否依然渗人',
          '检查是否每一句感叹号都能改成冷静的句号',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 4870000,
        sentenceCount: 190000,
        medianSentenceLength: 18.0,
        shortSentenceRatio: 0.28,
        longSentenceRatio: 0.36,
        alternationRate: 0.65,
        dialogueLineRatio: 0.42,
        dashPer1k: 0.10,
        ellipsisPer1k: 0.20,
        exclamationPer1k: 0.90,
        questionPer1k: 5.70,
      ),
      examples: [
        StyleExample(
          plain:
              '恐怖的走廊里弥漫着令人窒息的死寂，他吓得倒吸一口凉气，惊恐地喊道：“怎么多出了一扇门！太可怕了！”',
          styled:
              '走廊尽头原本是面贴着消防栓的实墙。\n\n顾行把手电筒光束压低，沿着踢脚线慢慢移过去。\n\n墙皮起泡那块的位置，眼下正镶着一扇掉漆的木门，铜把手擦得发亮，门牌号贴在人眼平齐的位置：404。\n\n整栋楼一共只有三层。\n\n他没去拧把手，顺手摸出兜里的红漆粉笔，在门框右下角画个短杠，转身往楼梯口退。',
          principle: '零感叹号、零「恐怖/窒息」，用「三层楼出现 404」与画粉笔退步写硬核诡异感',
        ),
        StyleExample(
          plain:
              '他知道鬼要来杀自己了，于是鼓起勇气，冷冷地说道：“这趟活我很危险，你必须加钱。”',
          styled:
              '门外抓门声停下时，手机电量还剩百分之十八。\n\n“这单原本只谈好清场到二楼。”顾行把背包带往肩上勒紧，“现在三楼以上也渗出东西，原本的三万块不够买我留在这里陪它耗到天亮。”\n\n电话那头沉默五秒：“再加五万，必须天亮前把门封死。”\n\n“先转一半，到账就下去拿水泥。”',
          principle: '把危急关头写成一笔清醒冷静的生意核算，立住务实求生人设',
        ),
      ],
    );
  }

  static StyleProfileData _buildEnsembleBanter() {
    return StyleProfileData(
      id: 'builtin.qidian.ensemble_banter',
      name: '群像机锋·清爽实战流',
      sourceNote: '内置精选预设 · 蒸馏自多角色群像机锋与清爽战斗推演万订名作（原创示范）',
      sampleCharCount: 2940000,
      confidence: 'high',
      fingerprintSummary:
          '声带隔离极清（每名队友/同僚口吻迥异）、战术交锋走位/时机交代得清清楚楚、抖包袱干净利落，几乎零 AI 套词。',
      tags: ['群像声带隔离', '清爽实战拆解', '职场/官场机锋', '干净幽默', '起点万订'],
      mustRules: [
        '多人在场时必须通过用词习惯、关注点与语速区分角色（技术派盯数据、老油条看人情、急性子抢话）',
        '战斗、竞技或交锋写清「站位、视野、时机、假动作与代价交换」，禁止一笔带过的光波对轰',
        '幽默感来自「正经人办正经事时的认知错位或精准补刀」，见好就收不强行拖梗',
        '对话推进不拖泥带水：谁接哪句话、谁悄悄退半步站侧翼，写得跟现场沙盘一样明白',
        '多调用常驻同事/战友/熟人参与协作与互损，拒绝主角单机唱独角戏',
      ],
      avoidRules: [
        '禁止所有配角像同一个人说话或只会齐声吹捧主角',
        '禁止用「电光火石间」「只见一道残影掠过」糊弄掉动作细节',
        '禁止油腻调戏或尬到脚趾抠地的强制搞笑旁白',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '多焦距第三人称限知（主视角跟进战术判断，切群像时贴各人反应）',
        distance: '适度拉开，像老道解说员或默契队友站在场边看局',
        temperature: '清爽明亮、干脆爽利，带着职场/战友间的默契打趣',
        interiority: '以快节奏临场算计与直白吐槽为主，少拖泥带水',
        cameraHabits: ['沙盘俯瞰交代站位', '特写手速/冷却/视线盲区', '三人以上交锋切分站位轮次'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '短句快打与紧凑因果长句并重，动作一环扣一环',
        longShortRatio: '中位句长 20 字，短句约三成，长句约四成一',
        punctuationRhythm: '句号反问爽利交替，适当感叹号落在大逆转或破防吐槽点',
        paragraphCadence: '对话快接快收，动作拆解按招式/节奏分段不糊一团',
        signatureMoves: ['看似闲聊拖时间，其实手里卡着冷却读秒刚好转好', '一行总结拆穿对方算盘'],
      ),
      diction: StyleDiction(
        register: '干净利落的现代白话，按角色职业混入行业黑话或市井口语',
        lexicalFields: ['方位距离', '时间差/冷却', '规矩潜规则', '默契暗号'],
        verbHabits: ['卡、骗、卡位、抢拍、兜底、顺拐', '动词精准对应站位变化'],
        imageSystems: ['棋盘落子、屏幕技能栏读秒、茶馆散场账桌'],
        sensoryWeights: '空间方位感与听觉时机敏锐，少虚幻形容词',
        bannedMoves: ['嘴角勾起一抹弧度', '恐怖如斯', '瞬间秒杀', '众人纷纷惊呼'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '从一次小配合失误、账目对不上或局势卡点切入',
        closings: '停在干净抢下先手、一句让对手哑口无言的反问或队伍散场',
        actInnerEnvRatio: '交互对白与行动拆解占八成，环境仅作战术遮挡/地形变量',
        transitions: '打完一波立刻算账或切复盘，绝不水过场',
      ),
      dialogue: StyleDialogue(
        lineLength: '短促交锋与抢话居多，长话只出现在复盘拆招或设局忽悠时',
        subtextLevel: '中等偏高——嘴上互相拆台，手里配合严丝合缝',
        tagHabits: '群戏三人以上用极简名字+动作接球（「老秦退半步」「小宋翻账本」），不写「笑着说道」',
        silenceAndGesture: '用直接扔过一把备用钥匙、抬手比个二字替代“我掩护你”',
      ),
      emotion: StyleEmotion(
        directness: '战友/同僚情谊全部落在关键时刻不言自明的补位与事后分赃里',
        preferredCarriers: ['嘴上吐槽菜却提前帮着卡好退路', '挨骂后顺手把热饭推过去'],
        intensityCurve: '胜负翻盘瞬间干脆痛快，绝不油腻煽情',
        avoidMoves: ['战前长篇战友情宣言', '动不动抱头痛哭'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '群演台词同质化（所有人同时喊“不可能！他怎么这么强！”）',
          '招式过程全部用「一番激烈交手后」跳过',
          '「不是实力不够，而是……」式复盘论文句',
        ],
        revisionChecks: [
          '遮住所有人名读一遍群戏对话，确认能靠口癖和立场分出三个不同角色',
          '检查战斗/交锋段是否写清了「凭什么赢、对方输在哪一步的节奏差」',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 2940000,
        sentenceCount: 112000,
        medianSentenceLength: 20.0,
        shortSentenceRatio: 0.30,
        longSentenceRatio: 0.41,
        alternationRate: 0.58,
        dialogueLineRatio: 0.52,
        dashPer1k: 0.12,
        ellipsisPer1k: 1.70,
        exclamationPer1k: 2.60,
        questionPer1k: 5.20,
      ),
      examples: [
        StyleExample(
          plain:
              '战斗非常激烈，三人配合默契，很快凭借强大实力击败对手，队友们纷纷称赞主角厉害。',
          styled:
              '左侧立柱后半步，老秦盾面刚往外顶出半尺，对面刺客的短匕刚好贴着铁沿擦出火星。\n\n空门只露零点四秒。\n\n“右二，卡他落脚。”陆川声线平稳，手里长棍没照面门抡，反手横扫对方后撤必经的那级石阶。\n\n“收到！”小宋从二楼栏杆抛下两枚烟雾弹，不往人脸上砸，专门炸在对方撤退视线上。\n\n刺客一脚踩空滑半寸，盾边顺势拍在肩窝。等烟散开，人已经被按在台阶下绑住手腕。\n\n老秦喘口气甩甩发麻的手腕：“川哥，下次卡零点四秒前能不能提前给个眼神？刚才我差点以为盾要被挑飞。”\n\n“给眼神对面也看见，再说，你不是接住么。”',
          principle: '写清站位、时间差与三人声带分工，战后互损收尾，清爽不油腻',
        ),
        StyleExample(
          plain:
              '上司严肃地问道：“这件事你到底怎么看？”他机智地回答，让所有人都折服。',
          styled:
              '茶碗盖刮过碗沿一声脆响，堂上几个主事齐刷刷低头看靴尖。\n\n韩主事把卷宗往桌心推半寸：“账面平平无奇，怎么偏偏少三百石陈粮？小裴，你管仓房，给个准话。”\n\n“回主事，鼠患。”裴远一本正经拱手，“这批仓鼠挑嘴，专吃上等粳米，还不咬麻袋，吃饱顺道替咱们把封条重新粘好。”\n\n角落里老账房没忍住噗嗤呛一口茶，赶紧低头装咳嗽。韩主事盯着他看三息，慢条斯理翻开下一本账簿：“行，那就把管抓老鼠的差役名单拿来我瞧瞧。”',
          principle: '用一本正经瞎话与旁人呛茶、翻账簿细节写出官场/职场机锋感',
        ),
      ],
    );
  }

  static StyleProfileData _buildEpicChronicle() {
    return StyleProfileData(
      id: 'builtin.qidian.epic_chronicle',
      name: '洪荒史诗·古韵权谋流',
      sourceNote: '内置精选预设 · 蒸馏自宏大玄幻战斗与文白权谋风万订名作（原创示范）',
      sampleCharCount: 3700000,
      confidence: 'high',
      fingerprintSummary:
          '大开大合的苍茫气象与市井烟火并置，战时硬桥硬马撕裂感拉满，平时文白交融、话里有话尽显山河气度。',
      tags: ['洪荒史诗', '文白交融', '权谋机锋', '硬核碰撞', '起点万订'],
      mustRules: [
        '用具体地质/气候/古物白描立住宏大尺度（风沙蚀骨的断碑、山坳雪雾、残刃缺口），少用空洞“亿万里”“神威”堆字',
        '文白比例克制在「现代白话为骨 + 少数凝练二字/四字书面语提气」，人人都听得懂却有古意',
        '重大战斗写出「蓄势 -> 物理碰撞/地形撕裂 -> 余波余韵」，力道实打实落进山石或兵刃崩口',
        '朝堂/宗门对话表面讲究分寸礼数，实则字字带钩；大人物也有吃热汤面、烤地瓜的接地气习惯',
        '允许留白写苍凉感与时间重量，重大取舍前把各方真实难处摆上台面',
      ],
      avoidRules: [
        '禁止为显古风生造生僻字或硬套满屏酸腐骈文',
        '禁止战力描写只会「一拳轰碎天地，法则哀鸣」的同质化虚词轰炸',
        '禁止让反派降智自曝或强行站队送死，各方都有自己的道理与算计',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '半全知史诗视角与主角贴身视角自然流转',
        distance: '宏观时如站在高崖俯瞰风雪山河，落回人物时又贴得近到能见鞋底泥垢',
        temperature: '苍凉厚重中带着一点人间暖火气与机锋冷幽默',
        interiority: '常以世事如棋的自省与人情冷暖对照，少现代小清新碎碎念',
        cameraHabits: ['极远景风沙山关起势', '特写刀锋微颤与茶水波纹', '战后静场看烟尘落定'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '沉稳有力的长短复合句，紧要一击忽用极短句斩断',
        longShortRatio: '中位句长 26 字，长句约五成，紧要处二成短句定音',
        punctuationRhythm: '句号沉稳，破折号与逗号拉长呼吸，感叹号极克制（< 2/千字）',
        paragraphCadence: '文戏如谈棋层层推进，武戏大开大合留足空间感',
        signatureMoves: ['先写风雪大势压城，再写城门下小摊一碗热羊汤', '棋局交锋三言两语点破杀机'],
      ),
      diction: StyleDiction(
        register: '凝练现代书面语掺入精当古典词汇（如「气机」「余烬」「折冲」）',
        lexicalFields: ['山川风雪', '兵刃金铁', '茶酒礼器', '朝野规矩'],
        verbHabits: ['劈、折、敛、渡、斟、叩', '讲究单字重动词的厚重质感'],
        imageSystems: ['雪夜马灯、缺口长剑、山海关残碑、青瓷裂纹'],
        sensoryWeights: '视觉纵深与风声金铁声响并重，辅以温度反差',
        bannedMoves: ['恐怖如斯', '瞬间石化', '令人窒息的威压', '嘴角上扬三分凉薄'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '可借风雪/茶局/古物起势，快速把局势压力或人物处境摊开',
        closings: '以风雪未停、一盏茶凉透或长剑归鞘余响收束，余韵悠长',
        actInnerEnvRatio: '权谋对话与动作交锋七成，山河环境白描两成，内省一成',
        transitions: '借季候更替、马蹄行途或一句传书切入下一幕',
      ),
      dialogue: StyleDialogue(
        lineLength: '长短参差，大人物惜字如金或看似闲话漫谈却步步紧逼',
        subtextLevel: '极高——表面谈茶叶价钱与旧年交情，实际决定一方势力生死',
        tagHabits: '搭配斟茶、理袖、按剑柄或望向檐外风雪，少空洞“叹道”',
        silenceAndGesture: '用茶盖久久不盖、指腹摩挲旧剑穗替代“他陷入了沉思”',
      ),
      emotion: StyleEmotion(
        directness: '情义与悲悯深沉内敛，常通过「送一程」「留一物」「替人掩埋旧事」兑现',
        preferredCarriers: ['同饮一碗粗茶', '明知不敌仍赴约', '风雪夜替旧友添半件蓑衣'],
        intensityCurve: '如江河蓄势，平时缓流深沉，决断时刻一泄千里后复归平静',
        avoidMoves: ['现代都市轻浮嘴炮', '廉价霸总式情话'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '无实感的玄幻虚词堆积（「混沌大道震颤，亿万生灵跪伏」）',
          '「不仅……而且……」式现代论文论证腔破坏古韵氛围',
          '「他的眼中闪过一丝凌厉」等轻飘高频套话',
        ],
        revisionChecks: [
          '战斗是否写了具体兵刃、地面、气浪受力的真实物理反馈',
          '权谋对话双方是否都言之有物、各护其利，而不是一方纯傻听训',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 3700000,
        sentenceCount: 110000,
        medianSentenceLength: 26.0,
        shortSentenceRatio: 0.20,
        longSentenceRatio: 0.50,
        alternationRate: 0.56,
        dialogueLineRatio: 0.40,
        dashPer1k: 0.20,
        ellipsisPer1k: 1.50,
        exclamationPer1k: 1.80,
        questionPer1k: 3.65,
      ),
      examples: [
        StyleExample(
          plain:
              '两大高手对决，爆发出的恐怖威压让天地都为之变色，周围的人无不心神震撼。',
          styled:
              '断崖边积雪被气浪扫空，露出底下铁灰色的冻岩。\n\n玄衣老者收拳回立，袖摆寸寸撕裂成布条，垂在半空猎猎作响；对面丈外，那口插进石缝的铁剑正发出细微嗡鸣，剑脊上多出一道头发丝粗细的白痕。\n\n风雪复又落下来，填进碎石缝里。山坳底下看热闹的几个行脚商谁也没出声，各自抓紧缰绳往坡后退三步。',
          principle: '不写「天地变色心神震撼」，只写冻岩露骨、袖口撕裂与剑脊白痕传递顶级交手余威',
        ),
        StyleExample(
          plain:
              '长老微笑着对他说：“年轻人，我看好你，但朝廷局势复杂，你要小心行事。”',
          styled:
              '白须老者把粗陶碗往火盆边推近两分，碗里那点汤面表面已经浮出半层薄油。\n\n“北境那道折子压在案头七日，该签押的人一个也没动笔。”他夹起一筷子萝卜干嚼得嘎吱响，“你若非要接这趟差事，鞋底得多垫两层毡布。雪厚，踩下去拔不出来。”\n\n陈恪捧起碗喝口热汤，点头：“晚辈记下，鞋坏再去您这儿讨一双。”',
          principle: '借粗陶汤面、鞋底毡布把朝堂凶险化作老者随口家常叮嘱，耐读有古味',
        ),
      ],
    );
  }

  static StyleProfileData _buildMinimalistIceberg() {
    return StyleProfileData(
      id: 'builtin.classic.minimalist_iceberg',
      name: '极简白描·冰山克制流',
      sourceNote: '内置精选预设 · 蒸馏自华语现当代与世界极简文学经典叙事机制（原创示范）',
      sampleCharCount: 240000,
      confidence: 'high',
      fingerprintSummary:
          '近乎零感叹号与零华丽形容词，专以日常物件、质朴动词和裸对话承载重如千钧的人事与情感（绝佳去 AI 味融合底卡）。',
      tags: ['极简白描', '冰山理论', '零感叹号', '文学经典', '去腻融合卡'],
      mustRules: [
        '禁止替人物贴情绪标签：不写「他悲痛欲绝/心如刀割」，只写他低头拍掉裤脚灰土、把剩饭拨进碗底',
        '全文严格压低感叹号（几近为零），所有冲击全靠极平淡陈述句的反差力量砸出来',
        '用具体可触的生活物件（旧棉袄、缺口粗碗、磨平的鞋跟、晒干的玉米）锚定人物处境与时代质感',
        '对话极其质朴克制，超过八成为不带修饰标签的直接对答，说话省字却情意十足',
        '作为「文风融合」副卡时，强烈推荐将其词汇质地层与情绪载体层并入任意网文主卡以洗去油腻腔',
      ],
      avoidRules: [
        '严禁滥用成语、西化抽象名词与排比抒情长句',
        '严禁使用「仿佛」「犹如」「宛如」「命运」「宿命」类廉价文学腔',
        '严禁感叹号刷屏，严禁作者跳出来帮读者点评人物多可怜或多伟大',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '第一人称回忆白描或极素净的第三人称平视视角',
        distance: '平视众生，既不俯视怜悯，也不煽情拔高',
        temperature: '表面如秋水或温吞井水，冰山之下翻涌极深的人生重量',
        interiority: '极少复杂抽象分析，心理只在最朴素的念头与算计里一闪而过',
        cameraHabits: ['平视固定长镜头', '落在一双粗糙手或一条土路上的长时间凝视', '以天气农时带过岁月流逝'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '质朴短句与平实流水句为主，不事雕琢，天然去饰',
        longShortRatio: '中位句长 20 字，长短句交替自然，极少生硬断句',
        punctuationRhythm: '几乎纯用句号与逗号，问号极克制，感叹号接近零',
        paragraphCadence: '短段推进如口述家常，重大变故也只两三行带过却力透纸背',
        signatureMoves: ['用极轻的日常对话交代极重的生离死别', '写完痛处只补一句天色或吃饭'],
      ),
      diction: StyleDiction(
        register: '千锤百炼的极素净口语白话，无半点网络词与翻译腔杂质',
        lexicalFields: ['衣食住行', '农时天气', '劳作手艺', '家常称谓'],
        verbHabits: ['蹲、端、攥、擦、背、埋、坐', '普通单音节动词写到极致'],
        imageSystems: ['井台石阶、旧布衫、夕阳晒谷场、微温的茶水'],
        sensoryWeights: '触觉、劳累感与光影冷暖极为实在，不用主观形容词',
        bannedMoves: ['震撼人心', '泪如雨下', '难以言喻的悲痛', '命运捉弄'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '平平实实交代人物正在做的一件具体活计或走着哪条路',
        closings: '常常停在一个平静动作、远处人声或天黑下来的自然景象上',
        actInnerEnvRatio: '动作与白描四成，裸对白五成，直白心念不超一成',
        transitions: '顺着天亮天黑、季节更替或走完一里路自然过渡',
      ),
      dialogue: StyleDialogue(
        lineLength: '简短家常，绝少长篇大论，句句贴着身份见识',
        subtextLevel: '深厚——没文化的人嘴里也能讲出最透亮也最疼人的朴素道理',
        tagHabits: '绝大部分只用「他说」「她问」或干脆裸对话，零修饰形容词标签',
        silenceAndGesture: '用半晌没作声、转过身去忙活或把好东西往对方碗里拨写透关爱',
      ),
      emotion: StyleEmotion(
        directness: '极度内敛的冰山表达：写十分痛只露一分形，剩九分留给读者自己疼',
        preferredCarriers: ['天冷多嘱咐一句穿衣', '走夜路手里提的半盏灯', '舍不得扔的旧物'],
        intensityCurve: '波澜不惊中暗流千尺，越是重大变故越写得安静',
        avoidMoves: ['任何哭天抢地式旁白渲染', '大段道德说教与主题升华'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '任何情绪形容词直接作标签（「绝望地」「痛苦地」「欣慰地」）',
          '「不是……而是……」「不仅……而且……」等现代议论文句式',
          '排比抒情与感叹号结尾',
        ],
        revisionChecks: [
          '删去段落里所有形容词和副词，看动词和名词本身是否已经把情意立住',
          '检查是否用了一句具体生活动作，替代掉原来的一整段心理感悟',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 240000,
        sentenceCount: 9600,
        medianSentenceLength: 20.0,
        shortSentenceRatio: 0.24,
        longSentenceRatio: 0.39,
        alternationRate: 0.58,
        dialogueLineRatio: 0.47,
        dashPer1k: 0.05,
        ellipsisPer1k: 0.05,
        exclamationPer1k: 0.10,
        questionPer1k: 2.05,
      ),
      examples: [
        StyleExample(
          plain:
              '老郑看着病床上的妻子，心里悲痛万分，眼泪止不住地流下来，感到生活无比绝望。',
          styled:
              '病房里热水瓶见底，老郑拎着去水房接一壶回来。\n\n他在床边蹲下身，拿湿毛巾把妻子额角擦干净，又把被角往里塞紧些。妻子的手瘦得只剩一层皮包骨头，搭在蓝条纹被面上。\n\n“水还烫，”他摸摸瓷碗沿，“再晾一会儿喝。”\n\n窗外麻雀在梧桐枝头扑棱飞走，老郑坐回塑料凳上，低头继续剥手里那半个橘子，把白丝一根根撕干净。',
          principle: '全段不用「悲痛/绝望/心疼」，借擦额角、塞被角与细撕橘子白丝承载全部深情',
        ),
        StyleExample(
          plain:
              '父亲虽然平时严厉，但在离别时还是十分关爱儿子，嘱咐他一定要照顾好自己。',
          styled:
              '渡口风大，父亲把那只编织袋从肩上卸下来，靠着青石礅立稳。\n\n“车票放贴身兜里，别跟行李塞一块儿。”\n\n“放着呢。”\n\n“到站吃口热的，别省那几块钱买凉饼。”父亲从棉袄内兜摸出两张折叠整齐的零票塞进儿子掌心，“走吧，赶这班船。”\n\n儿子回头时，父亲已经背起空扁担往坡上走，没再转过身。',
          principle: '全裸对话加塞零票、背扁担背影，零感叹号零形容词写透父子深沉牵挂',
        ),
      ],
    );
  }

  static StyleProfileData _buildCoolWitSciFi() {
    return StyleProfileData(
      id: 'builtin.classic.cool_wit_scifi',
      name: '硬核冷峻·机锋讽刺流',
      sourceNote: '内置精选预设 · 蒸馏自硬科幻宏大叙事与机锋讽刺文学经典（原创示范）',
      sampleCharCount: 1200000,
      confidence: 'high',
      fingerprintSummary:
          '冷峻如手术报告般的物理奇观推演，结合精准刺破人情虚伪的锋利奇喻与高密度对话交锋，理性与机锋并存。',
      tags: ['硬科幻质感', '冷峻奇观', '世态机锋', '精准奇喻', '文学经典'],
      mustRules: [
        '设定与奇观先交代可感知的物理尺度与精确约束，再用日常事物作一个精准但绝不落俗的奇喻',
        '人际交锋多用微讽、暗讽与话赶话机锋：揭示人物虚伪、小算盘或体面底下的滑稽感',
        '宏观危机前保持客观冷峻笔调——越是关乎文明存亡或重大博弈，叙述者语气越像冷静记录员',
        '长句拆解严谨因果或人情曲折，短句如针刺破伪装，节奏张弛分明',
        '对话占比可以偏高，但每句都有信息增量或态度博弈，不许讲废话水字数',
      ],
      avoidRules: [
        '禁止「像一把精准的手术刀」「像一台精密仪器」「宛如神迹」等 AI 用烂的俗套比喻',
        '禁止用空洞热血煽情词代替硬核规则推演或利益博弈',
        '禁止「不仅……而且……」「从某种意义上说」式汇报腔连接词',
      ],
      narrativeVoice: StyleNarrativeVoice(
        pov: '高明察力的第三人称全知或知性主角贴身限知',
        distance: '保持半步审视距离，像一位懂物理又看透世态人情的观察者',
        temperature: '清冷锋利——看技术带着惊奇敬畏，看人心带着微凉诙谐',
        interiority: '以犀利冷静的拆解观察代替情绪化内耗',
        cameraHabits: ['微观实验室/客厅小算盘与宏观星空/时代格局并切', '抓人物言行微小露馅处特写'],
      ),
      sentenceSyntax: StyleSentenceSyntax(
        shape: '逻辑严密的绵长陈述句与锋利一针见血短句交错',
        longShortRatio: '中位句长 25 字，长句约五成，核心讽刺或结论短句切停',
        punctuationRhythm: '句号与破折号穿插做讽刺转折，极少感叹号',
        paragraphCadence: '思辨与推演扎实成段，交锋对话紧促交错',
        signatureMoves: ['先给正经体面的大前提，紧接一个贴地却扎心的现实比方', '物理数字对照人情冷暖'],
      ),
      diction: StyleDiction(
        register: '高质感知性现代汉语，词汇精确不浮夸，兼顾科学质感与世俗洞察',
        lexicalFields: ['物理尺度', '体面修辞', '博弈筹码', '日常生活反讽物'],
        verbHabits: ['校准、拆穿、敷衍、丈量、搁置、偏移', '精准冷冽'],
        imageSystems: ['精密刻度上的微小误差、礼貌笑容后的冷账本、星空下的茶渍'],
        sensoryWeights: '空间尺度对比与言辞微表情捕捉并重',
        bannedMoves: ['精密仪器', '手术刀般', '不可否认的是', '令人叹为观止'],
      ),
      sceneRhythm: StyleSceneRhythm(
        openings: '以一个反常识现象、一段客套虚伪对话或精确时间坐标开篇',
        closings: '停在一个冷峻的客观结论、一句戳破体面的回嘴或巨大尺度留白上',
        actInnerEnvRatio: '交锋对话与思辨六成，实验/环境尺度描写三成，动作一成',
        transitions: '借观察尺度拉远或话题冷转切场',
      ),
      dialogue: StyleDialogue(
        lineLength: '长短并用：聪明人装傻时短答，互相试探或借题发挥时绵里藏针',
        subtextLevel: '极高——每句夸奖里藏着半句挖苦，每句客气里都在划定地盘',
        tagHabits: '说话前后配小道具（擦镜片、敲计算器、拨茶沫），不用滥俗表情标签',
        silenceAndGesture: '用礼貌点头后立刻把文件扣上、或低头看表代替反驳',
      ),
      emotion: StyleEmotion(
        directness: '高度理性压舱：荒诞感与苍凉感留给读者细品，叙事者本身绝不激动',
        preferredCarriers: ['对微小物理细节的执念', '危机里依然讲究的一点体面', '冷幽默自嘲'],
        intensityCurve: '理性推演层层加码，直到冷峻真相或反讽瞬间豁然开朗',
        avoidMoves: ['廉价道德批判', '动辄激动喊叫'],
      ),
      antiAI: StyleAntiAI(
        forbiddenPatterns: [
          '「这不仅关乎科学，更关乎人性」式正确废话总结',
          '滥用「精密仪器」「数据流」等廉价科幻模板词',
          '人物讲完机锋台词后旁白主动解释“这句话意在讽刺……”',
        ],
        revisionChecks: [
          '检查每个比喻：是否真像现实生活里能想到的新鲜观察，而非 AI 高频词',
          '删掉任何直接点破讽刺意图的旁白解释句',
        ],
      ),
      localMetrics: const StyleMetricsSnapshot(
        sampleCharCount: 1200000,
        sentenceCount: 38000,
        medianSentenceLength: 25.0,
        shortSentenceRatio: 0.17,
        longSentenceRatio: 0.50,
        alternationRate: 0.55,
        dialogueLineRatio: 0.72,
        dashPer1k: 1.20,
        ellipsisPer1k: 0.15,
        exclamationPer1k: 2.10,
        questionPer1k: 3.90,
      ),
      examples: [
        StyleExample(
          plain:
              '李主任在会上虚伪地称赞年轻人的提案，其实内心根本不想批预算，两人展开了一场精彩的交锋。',
          styled:
              '李主任把那份三十页的可行性报告捧在手里端详三分钟，赞叹得极其诚恳，仿佛正欣赏一幅不便挂在自家客厅的名画。\n\n“小周这份构想很有远见，”他摘下老花镜轻轻擦拭，“只是院里今年的经费像块缩水的旧羊毛衫，勉强拉扯，怕是要把领口扯散线。你年轻，有魄力，先拿十万块回去试着把轮廓搭起来？”\n\n周明端起纸杯抿一口温水，笑得同样体面：“主任放心，十万块够买三箱打印纸，我们先把未来二十年的结题报告印齐整，省得到时候耽误各位领导签字。”',
          principle: '用「不便挂客厅的名画」「缩水羊毛衫」与打印纸回敬，不用旁白解释谁虚伪、谁机锋',
        ),
        StyleExample(
          plain:
              '观测站收到了来自深空的神秘信号，科学家们震惊极了，意识到人类可能并不孤单。',
          styled:
              '射电阵列的打印纸在凌晨三点十二分停顿半秒。\n\n没有外星舰队遮蔽太阳，也没有警报灯疯转。值班员赵衡只是用红笔圈出波形图上那组违背热力学随机分布的素数间隔，抬头看一眼墙上的石英钟。\n\n距离信号源两百光年外，任何此刻发回的问候都要等到曾孙辈才有机会拆信。\n\n他往保温杯里续半杯热水，开始按流程填写《异常频段一级备查表》。',
          principle: '用两百光年延迟、石英钟与填写备查表的冷静对比，写出硬科幻特有的冷峻尺度感',
        ),
      ],
    );
  }
}
