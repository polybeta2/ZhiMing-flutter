import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../network/system_proxy_resolver.dart';
import '../platform/background_keep_alive.dart';
import 'llm_types.dart';

/// OpenAI 兼容 SSE 流式客户端：
/// - 修复原版 B5：分离连接超时（20s）与分片空闲超时（90s），不再因长思考/长输出 120s 总时长硬断；
/// - 完整支持 reasoning_content / reasoning / content / usage / finish_reason / 流中 error 帧；
/// - 支持默认推理强度注入、思考模式 32K 输出兜底、「思考链饿死正文」明确报错与端点扩展降级缓存；
/// - 支持可选 HTTP 代理配置。
class OpenAiSseClient implements LLMClient {
  OpenAiSseClient({
    required String baseUrl,
    required this.apiKey,
    required this.model,
    this.proxyUrl,
    this.defaultReasoningEffort,
    Dio? dio,
  }) : _baseUrl = baseUrl.trim(),
       _dio = dio ?? _createDio(proxyUrl);

  final String _baseUrl;
  final String apiKey;
  final String model;
  final String? proxyUrl;
  final ReasoningEffort? defaultReasoningEffort;
  final Dio _dio;

  /// 记录已知不支持 `response_format` / `reasoning_effort` 等扩展参数的网关+模型组合，
  /// 避免每次请求都重复试探一次 HTTP 400/422 往返。
  static final Set<String> _unsupportedExtensionEndpoints = <String>{};

  @visibleForTesting
  static void clearUnsupportedExtensionCache() {
    _unsupportedExtensionEndpoints.clear();
  }

  /// 测试钩子：允许单测覆盖退避时长与自动保活开关。
  @visibleForTesting
  static List<Duration>? debugRetryBackoffs;

  @visibleForTesting
  static bool enableAutoKeepAlive = true;

  static const int maxRetries = 3;

  String _extensionCacheKey(ReasoningEffort? effort) =>
      '$_baseUrl|${model.trim()}|${effort?.wireValue ?? 'default'}';

  static bool _looksLikeEffortRejection(String body) {
    final lower = body.toLowerCase();
    return lower.contains('reasoning_effort') ||
        lower.contains('reasoning') ||
        lower.contains('effort');
  }

  /// 判断是否为内容安全/审核拦截类错误（此类错误重试无意义，应立刻中止并明确提示用户）。
  static bool isContentModerationError({
    int? statusCode,
    String? code,
    String? type,
    required String message,
  }) {
    final combined = '${code ?? ''} ${type ?? ''} $message'.toLowerCase();
    const moderationMarkers = [
      'data_inspection_failed',
      'content_filter',
      'inappropriate content',
      'content_policy',
      'policy_violation',
      'safety_check',
      'prohibited_content',
      'sensitive',
      'moderation',
      'unsafe',
      '内容安全',
      '审核',
      '违禁',
      '敏感内容',
    ];
    for (final m in moderationMarkers) {
      if (combined.contains(m)) return true;
    }
    if (statusCode == 403 &&
        (combined.contains('policy') ||
            combined.contains('safety') ||
            combined.contains('blocked') ||
            combined.contains('filter') ||
            combined.contains('content'))) {
      return true;
    }
    return false;
  }

  /// 判断流中错误帧是否属于确定性不可重试错误（内容审核 / 鉴权失败 / 余额不足 / 超长上下文 / 模型不存在）。
  static bool isNonRetryableInStreamError(InStreamErrorDetail detail) {
    if (isContentModerationError(
      code: detail.code,
      type: detail.type,
      message: detail.message,
    )) {
      return true;
    }
    final combined =
        '${detail.code ?? ''} ${detail.type ?? ''} ${detail.message}'
            .toLowerCase();
    const nonRetryableMarkers = [
      'invalid_api_key',
      'authentication',
      'unauthorized',
      'insufficient_quota',
      'billing',
      'context_length_exceeded',
      'model_not_found',
      'invalid_request_error',
    ];
    for (final m in nonRetryableMarkers) {
      if (combined.contains(m)) return true;
    }
    return false;
  }

  static Dio _createDio(String? proxyUrl) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 150),
        validateStatus: (_) => true,
      ),
    );
    final trimmedProxy = proxyUrl?.trim();
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        if (trimmedProxy != null && trimmedProxy.isNotEmpty) {
          final cleaned = trimmedProxy.replaceFirst(
            RegExp(r'^https?://', caseSensitive: false),
            '',
          );
          client.findProxy = (_) => 'PROXY $cleaned';
        } else {
          client.findProxy = SystemProxyResolver.instance.findProxyForUri;
        }
        return client;
      },
    );
    return dio;
  }

  Uri _buildEndpoint(String suffix) {
    if (_baseUrl.isEmpty) throw LLMException.invalidUrl();
    final normalized = _baseUrl.endsWith('/') ? _baseUrl : '$_baseUrl/';
    final uri = Uri.tryParse('$normalized$suffix');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw LLMException.invalidUrl();
    }
    return uri;
  }

  bool get _supportsExplicitCacheControl =>
      model.toLowerCase().contains('claude') ||
      _baseUrl.toLowerCase().contains('anthropic');

  /// 构造请求体：支持 JSON Mode、reasoning_effort 与 Anthropic 显式 cache_control 断点
  static Map<String, dynamic> buildRequestBody({
    required String model,
    required List<LLMMessage> messages,
    required GenerationConfig config,
    bool useExplicitCacheControl = false,
  }) {
    return <String, dynamic>{
      'model': model,
      'stream': true,
      'temperature': config.temperature,
      'max_tokens': config.maxTokens,
      'messages': [
        for (final m in messages)
          m.toJson(withCacheControl: useExplicitCacheControl),
      ],
      if (config.includeUsage) 'stream_options': {'include_usage': true},
      if (config.jsonMode) 'response_format': {'type': 'json_object'},
      if (config.reasoningEffort != null)
        'reasoning_effort': config.reasoningEffort!.wireValue,
    };
  }

  @override
  Stream<StreamEvent> streamChat(
    List<LLMMessage> messages, {
    required GenerationConfig config,
    CancelToken? cancelToken,
  }) async* {
    final uri = _buildEndpoint('chat/completions');
    final resolvedEffort = config.reasoningEffort ?? defaultReasoningEffort;
    final isThinkingEnabled =
        resolvedEffort != null && resolvedEffort.isThinkingEnabled;
    final resolvedMaxTokens =
        (isThinkingEnabled &&
            config.maxTokens >= 12288 &&
            config.maxTokens < 32768)
        ? math.max(config.maxTokens, 32768)
        : config.maxTokens;
    final resolvedConfig = GenerationConfig(
      temperature: config.temperature,
      maxTokens: resolvedMaxTokens,
      includeUsage: config.includeUsage,
      jsonMode: config.jsonMode,
      reasoningEffort: resolvedEffort,
      enablePromptCacheControl: config.enablePromptCacheControl,
    );

    final extCacheKey = _extensionCacheKey(resolvedEffort);
    var allowOptionalExtensions =
        !_unsupportedExtensionEndpoints.contains(extCacheKey);
    final hasOptionalExtensions =
        resolvedConfig.jsonMode ||
        resolvedConfig.reasoningEffort != null ||
        (resolvedConfig.enablePromptCacheControl &&
            _supportsExplicitCacheControl);

    if ((proxyUrl ?? '').trim().isEmpty) {
      await SystemProxyResolver.instance.refresh();
    }
    final useKeepAlive = enableAutoKeepAlive;
    if (useKeepAlive) {
      await BackgroundKeepAliveService.instance.acquire();
    }
    try {
      const totalAttempts = 1 + maxRetries;
      for (var attempt = 0; attempt < totalAttempts; attempt++) {
        if (cancelToken?.isCancelled ?? false) return;
        var yieldedAnyDelta = false;

        final effectiveConfig = allowOptionalExtensions
            ? resolvedConfig
            : GenerationConfig(
                temperature: resolvedConfig.temperature,
                maxTokens: resolvedConfig.maxTokens,
                includeUsage: resolvedConfig.includeUsage,
              );
        final useCache =
            allowOptionalExtensions &&
            effectiveConfig.enablePromptCacheControl &&
            _supportsExplicitCacheControl;
        final body = buildRequestBody(
          model: model,
          messages: messages,
          config: effectiveConfig,
          useExplicitCacheControl: useCache,
        );

        Response<ResponseBody> response;
        try {
          response = await _dio.postUri<ResponseBody>(
            uri,
            data: body,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              validateStatus: (_) => true,
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'text/event-stream',
                'Authorization': 'Bearer $apiKey',
              },
            ),
          );
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) return;
          final isLast = attempt >= maxRetries;
          if (!isLast && _isRetryableDio(e)) {
            yield StreamRetryReset(
              attempt: attempt + 1,
              maxRetries: maxRetries,
              reason: e.type.name,
            );
            await _retryBackoff(attempt, cancelToken);
            continue;
          }
          final detail = e.error?.toString() ?? e.message ?? e.type.name;
          throw LLMException(
            LLMException.redactCredentials('网络请求失败（${e.type.name}）：$detail'),
          );
        }

        final status = response.statusCode ?? 0;
        final streamBody = response.data;
        if (streamBody == null) {
          if (attempt < maxRetries) {
            yield StreamRetryReset(
              attempt: attempt + 1,
              maxRetries: maxRetries,
              reason: 'HTTP $status empty body',
            );
            await _retryBackoff(attempt, cancelToken);
            continue;
          }
          throw LLMException.httpStatus(status, '响应体为空');
        }

        if (status != 200) {
          final buffer = StringBuffer();
          await for (final chunk in streamBody.stream) {
            buffer.write(utf8.decode(chunk, allowMalformed: true));
            if (buffer.length >= 4096) {
              buffer.write('……');
              break;
            }
          }
          final errBody = buffer.toString();
          if (isContentModerationError(statusCode: status, message: errBody)) {
            final safe = LLMException.redactCredentials(errBody);
            final clipped = safe.length > 220
                ? '${safe.substring(0, 220)}…'
                : safe;
            throw LLMException(
              '上游服务商内容审核拦截（$status）：$clipped（已中止重试，建议切换模型/通道或调整措辞）',
              statusCode: status,
            );
          }
          if ((status == 400 || status == 422) &&
              allowOptionalExtensions &&
              hasOptionalExtensions) {
            // 扩展高档位（Xhigh / Max / Ultra）被端点明确拒绝时，直接给出清晰提示便于用户改选可用档位，
            // 不静默吞掉也不污染标准档位缓存。
            if (resolvedEffort != null &&
                resolvedEffort.isExtendedTier &&
                _looksLikeEffortRejection(errBody)) {
              final safe = LLMException.redactCredentials(errBody);
              final clipped = safe.length > 200
                  ? '${safe.substring(0, 200)}…'
                  : safe;
              throw LLMException(
                '当前 API 端点不支持 Effort「${resolvedEffort.label}」'
                '（${resolvedEffort.wireValue}），请在 Effort 选择条改选其他档位。'
                '服务端返回：$clipped',
                statusCode: status,
              );
            }
            if (attempt < maxRetries) {
              _unsupportedExtensionEndpoints.add(extCacheKey);
              allowOptionalExtensions = false;
              continue;
            }
          }
          if (attempt < maxRetries && _isRetryableStatus(status)) {
            yield StreamRetryReset(
              attempt: attempt + 1,
              maxRetries: maxRetries,
              reason: 'HTTP $status',
            );
            await _retryBackoff(attempt, cancelToken);
            continue;
          }
          throw LLMException.httpStatus(status, errBody);
        }

        final lineStream = streamBody.stream
            .cast<List<int>>()
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter());

        var contentChars = 0;
        var reasoningChars = 0;
        String? finishReason;

        try {
          await for (final line in lineStream) {
            if (cancelToken?.isCancelled ?? false) return;
            if (!line.startsWith('data:')) continue;
            final payload = line.substring(5).trim();
            if (payload.isEmpty) continue;
            if (payload == '[DONE]') break;

            final errorDetail = extractInStreamErrorDetail(payload);
            if (errorDetail != null) {
              if (isContentModerationError(
                code: errorDetail.code,
                type: errorDetail.type,
                message: errorDetail.message,
              )) {
                final codeTag = errorDetail.code != null
                    ? '（${errorDetail.code}）'
                    : '';
                throw LLMException(
                  '上游服务商内容审核拦截$codeTag：${LLMException.redactCredentials(errorDetail.message)}（已中止重试，建议切换模型/通道或调整措辞）',
                  statusCode: 403,
                );
              }
              if (isNonRetryableInStreamError(errorDetail)) {
                throw LLMException.httpStatus(400, errorDetail.message);
              }
              if (attempt < maxRetries) {
                throw _TransientStreamRetrySignal(errorDetail.message);
              }
              throw LLMException.httpStatus(503, errorDetail.message);
            }
            final chunkFinish = extractFinishReason(payload);
            if (chunkFinish != null) {
              finishReason = chunkFinish;
            }
            for (final event in extractEvents(payload)) {
              if (event is ContentDelta && event.text.isNotEmpty) {
                yieldedAnyDelta = true;
                contentChars += event.text.length;
                yield event;
              } else if (event is ReasoningDelta && event.text.isNotEmpty) {
                yieldedAnyDelta = true;
                reasoningChars += event.text.length;
                yield event;
              } else if (event is UsageReport) {
                yield (event.finishReason == null && finishReason != null)
                    ? UsageReport(
                        promptTokens: event.promptTokens,
                        completionTokens: event.completionTokens,
                        cachedTokens: event.cachedTokens,
                        reasoningTokens: event.reasoningTokens,
                        cacheCreationTokens: event.cacheCreationTokens,
                        finishReason: finishReason,
                      )
                    : event;
              } else {
                yield event;
              }
            }
          }
          if (finishReason != null &&
              const {'content_filter', 'sensitive', 'safety'}.contains(
                finishReason.toLowerCase(),
              )) {
            throw LLMException(
              '上游模型触发内容安全过滤（finish_reason=$finishReason），输出已被截断，建议切换模型/通道或调整措辞。',
              statusCode: 403,
            );
          }
          if (contentChars == 0 &&
              reasoningChars > 0 &&
              finishReason == 'length') {
            throw LLMException(
              '模型思考过程（$reasoningChars 字）耗尽了最大输出上限（${effectiveConfig.maxTokens} tokens），导致正文输出为空。建议在「设置 → 推理思考模式」选择「智能分级（推荐）」或调大模型的最大输出 Token。',
            );
          }
          return;
        } on _TransientStreamRetrySignal catch (sig) {
          if (yieldedAnyDelta) {
            yield StreamRetryReset(
              attempt: attempt + 1,
              maxRetries: maxRetries,
              reason: sig.reason,
            );
          }
          await _retryBackoff(attempt, cancelToken);
          continue;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) return;
          final detail = e.error?.toString() ?? e.message ?? e.type.name;
          if (attempt < maxRetries) {
            if (yieldedAnyDelta) {
              yield StreamRetryReset(
                attempt: attempt + 1,
                maxRetries: maxRetries,
                reason: detail,
              );
            }
            await _retryBackoff(attempt, cancelToken);
            continue;
          }
          throw LLMException(
            LLMException.redactCredentials('流式读取中断（${e.type.name}）：$detail'),
          );
        } catch (e) {
          if (e is LLMException) rethrow;
          if (attempt < maxRetries) {
            if (yieldedAnyDelta) {
              yield StreamRetryReset(
                attempt: attempt + 1,
                maxRetries: maxRetries,
                reason: '$e',
              );
            }
            await _retryBackoff(attempt, cancelToken);
            continue;
          }
          throw LLMException(LLMException.redactCredentials('流式读取异常：$e'));
        }
      }
    } finally {
      if (useKeepAlive) {
        await BackgroundKeepAliveService.instance.release();
      }
    }
  }

  static bool _isRetryableStatus(int code) =>
      code == 408 ||
      code == 429 ||
      code == 500 ||
      code == 502 ||
      code == 503 ||
      code == 504;

  static bool _isRetryableDio(DioException e) => switch (e.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.connectionError ||
    DioExceptionType.unknown => true,
    _ => false,
  };

  static Future<void> _retryBackoff(
    int attempt,
    CancelToken? cancelToken,
  ) async {
    final schedule =
        debugRetryBackoffs ??
        const [
          Duration(milliseconds: 1200),
          Duration(milliseconds: 2500),
          Duration(milliseconds: 4000),
        ];
    final target =
        attempt < schedule.length ? schedule[attempt] : schedule.last;
    final ms = target.inMilliseconds;
    if (ms <= 0) return;
    for (var elapsed = 0; elapsed < ms; elapsed += 200) {
      if (cancelToken?.isCancelled ?? false) return;
      final step = math.min(200, ms - elapsed);
      await Future<void>.delayed(Duration(milliseconds: step));
    }
  }

  @override
  Future<String> testConnection({CancelToken? cancelToken}) async {
    final buffer = StringBuffer();
    var sawReasoning = false;
    await for (final event in streamChat(
      const [LLMMessage(role: LLMRole.user, content: '回复“连接成功”四个字')],
      config: const GenerationConfig(
        temperature: 0,
        maxTokens: 512,
        includeUsage: false,
        reasoningEffort: ReasoningEffort.none,
      ),
      cancelToken: cancelToken,
    )) {
      if (event is ContentDelta) {
        buffer.write(event.text);
      } else if (event is StreamRetryReset) {
        buffer.clear();
      } else if (event is ReasoningDelta && event.text.isNotEmpty) {
        sawReasoning = true;
      }
    }
    final out = buffer.toString().trim();
    if (out.isEmpty && sawReasoning) return '连接成功（推理模型已响应）';
    return out;
  }

  @override
  Future<List<String>> fetchModelIds({CancelToken? cancelToken}) async {
    final res = await fetchModelsWithCapabilities(cancelToken: cancelToken);
    return res.modelIds;
  }

  /// 拉取 `/models` 列表并同时解析各模型可能附带的 Effort 能力元数据
  Future<
    ({List<String> modelIds, Map<String, EffortCapabilities> capabilities})
  >
  fetchModelsWithCapabilities({CancelToken? cancelToken}) async {
    if ((proxyUrl ?? '').trim().isEmpty) {
      await SystemProxyResolver.instance.refresh();
    }
    final uri = _buildEndpoint('models');
    final response = await _dio.getUri<dynamic>(
      uri,
      cancelToken: cancelToken,
      options: Options(
        receiveTimeout: const Duration(seconds: 20),
        validateStatus: (_) => true,
        headers: {'Authorization': 'Bearer $apiKey'},
      ),
    );
    final status = response.statusCode ?? 0;
    if (status != 200) {
      throw LLMException.httpStatus(status, '${response.data ?? ''}');
    }
    final data = response.data is String
        ? jsonDecode(response.data as String)
        : response.data;
    if (data is! Map || data['data'] is! List) {
      throw LLMException.decoding('$data');
    }
    final ids = <String>[];
    final capabilities = <String, EffortCapabilities>{};
    for (final item in data['data'] as List) {
      if (item is Map && item['id'] is String) {
        final id = item['id'] as String;
        ids.add(id);
        final cap = parseSupportedEffortsFromModelObject(item);
        if (cap.fromEndpoint) {
          capabilities[id] = cap;
        }
      }
    }
    ids.sort();
    return (modelIds: ids, capabilities: capabilities);
  }

  /// 探测当前 `model` 在该端点支持的 Effort 档位：
  /// 1) 优先读取 `GET /models` 中对应模型对象（顺带缓存同端点所有声明了能力字段的模型）；
  /// 2) 若未声明，再尝试 `GET /models/{model}`（部分网关仅在单模型详情接口返回能力元数据）；
  /// 3) 均未声明或请求异常时安全回退为 [EffortCapabilities.fallbackAll]（UI 展示全部 7 档）。
  Future<
    ({
      EffortCapabilities target,
      Map<String, EffortCapabilities> allDiscovered,
    })
  >
  probeModelEffortCapabilities({CancelToken? cancelToken}) async {
    final targetModel = model.trim();
    final discovered = <String, EffortCapabilities>{};
    try {
      final res = await fetchModelsWithCapabilities(cancelToken: cancelToken);
      discovered.addAll(res.capabilities);
      final matched = _matchCapability(discovered, targetModel);
      if (matched != null && matched.fromEndpoint) {
        return (target: matched, allDiscovered: discovered);
      }
    } catch (_) {
      // 忽略 /models 失败，继续尝试单模型接口或直接回退全档位
    }

    if (targetModel.isNotEmpty && !(cancelToken?.isCancelled ?? false)) {
      try {
        final singleUri = _buildEndpoint(
          'models/${Uri.encodeComponent(targetModel)}',
        );
        final resp = await _dio.getUri<dynamic>(
          singleUri,
          cancelToken: cancelToken,
          options: Options(
            receiveTimeout: const Duration(seconds: 8),
            validateStatus: (_) => true,
            headers: {'Authorization': 'Bearer $apiKey'},
          ),
        );
        if ((resp.statusCode ?? 0) == 200 && resp.data != null) {
          final parsed = resp.data is String
              ? jsonDecode(resp.data as String)
              : resp.data;
          if (parsed is Map) {
            final cap = parseSupportedEffortsFromModelObject(parsed);
            if (cap.fromEndpoint) {
              discovered[targetModel] = cap;
              return (target: cap, allDiscovered: discovered);
            }
          }
        }
      } catch (_) {}
    }

    return (
      target: const EffortCapabilities.fallbackAll(),
      allDiscovered: discovered,
    );
  }

  static EffortCapabilities? _matchCapability(
    Map<String, EffortCapabilities> map,
    String targetModel,
  ) {
    if (map.containsKey(targetModel)) return map[targetModel];
    final lower = targetModel.toLowerCase();
    for (final entry in map.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  /// 从任意 OpenAI 兼容网关返回的单条模型元数据 JSON 中提取可用 Effort 档位。
  /// 兼容 OpenAI / OpenRouter / LiteLLM / NewAPI / OneAPI / 自定义网关的常见字段结构。
  static EffortCapabilities parseSupportedEffortsFromModelObject(
    Map<dynamic, dynamic> obj,
  ) {
    final rawStrings = <String>[];
    final found = <ReasoningEffort>[];

    void collectValues(dynamic value) {
      if (value is List) {
        for (final item in value) {
          if (item is String && item.trim().isNotEmpty) {
            rawStrings.add(item.trim());
            final parsed = ReasoningEffort.tryParse(item);
            if (parsed != null && !found.contains(parsed)) {
              found.add(parsed);
            }
          } else if (item is Map) {
            final v = item['value'] ?? item['id'] ?? item['name'];
            if (v is String && v.trim().isNotEmpty) {
              rawStrings.add(v.trim());
              final parsed = ReasoningEffort.tryParse(v);
              if (parsed != null && !found.contains(parsed)) {
                found.add(parsed);
              }
            }
          }
        }
      } else if (value is Map) {
        for (final k in const [
          'enum',
          'values',
          'options',
          'supported',
          'allowed',
          'levels',
          'efforts',
        ]) {
          if (value.containsKey(k)) {
            collectValues(value[k]);
          }
        }
      }
    }

    const effortListKeys = <String>{
      'supported_reasoning_efforts',
      'reasoning_efforts',
      'reasoning_effort_levels',
      'allowed_reasoning_efforts',
      'reasoning_effort_values',
      'effort_levels',
      'supported_efforts',
      'efforts',
      'reasoning_effort',
      'effort',
    };

    const nestedContainers = <String>{
      'capabilities',
      'parameters',
      'extra_params',
      'reasoning',
      'metadata',
      'config',
      'model_info',
      'data',
    };

    void scanMap(Map<dynamic, dynamic> map, int depth) {
      if (depth > 4) return;
      for (final entry in map.entries) {
        final key = entry.key.toString().toLowerCase();
        final val = entry.value;
        if (effortListKeys.contains(key)) {
          if (val is List || val is Map) {
            collectValues(val);
          }
        }
        if (val is Map && nestedContainers.contains(key)) {
          scanMap(val, depth + 1);
        }
      }
    }

    scanMap(obj, 0);

    if (found.isEmpty) {
      return const EffortCapabilities.fallbackAll();
    }

    // 保持标准顺序（OFF -> Low -> Medium -> High -> Xhigh -> Max -> Ultra；若有 minimal 保留在 OFF 与 Low 之间）
    const canonicalOrder = [
      ReasoningEffort.none,
      ReasoningEffort.minimal,
      ReasoningEffort.low,
      ReasoningEffort.medium,
      ReasoningEffort.high,
      ReasoningEffort.xhigh,
      ReasoningEffort.max,
      ReasoningEffort.ultra,
    ];
    final ordered = [
      for (final tier in canonicalOrder)
        if (found.contains(tier)) tier,
    ];
    return EffortCapabilities(
      supportedEfforts: ordered,
      fromEndpoint: true,
      rawValues: rawStrings,
    );
  }

  /// 提取单帧 SSE 中的 `choices[0].finish_reason`
  static String? extractFinishReason(String payload) {
    dynamic decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final first = choices.first;
    if (first is! Map) return null;
    final reason = first['finish_reason']?.toString().trim();
    return (reason == null || reason.isEmpty) ? null : reason;
  }

  /// 解析单帧 SSE JSON：可同时包含思维链、正文与用量信息
  static List<StreamEvent> extractEvents(String payload) {
    dynamic decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map<String, dynamic>) return const [];

    final events = <StreamEvent>[];
    String? finishReason;
    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final rawReason = first['finish_reason']?.toString().trim();
        if (rawReason != null && rawReason.isNotEmpty) {
          finishReason = rawReason;
        }
      }
      if (first is Map && first['delta'] is Map) {
        final delta = first['delta'] as Map;
        final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
        if (reasoning is String && reasoning.isNotEmpty) {
          events.add(ReasoningDelta(reasoning));
        }
        final content = delta['content'];
        if (content is String && content.isNotEmpty) {
          events.add(ContentDelta(content));
        }
      }
    }
    final usage = decoded['usage'];
    if (usage is Map) {
      final prompt =
          (usage['prompt_tokens'] as num?)?.toInt() ??
          (usage['input_tokens'] as num?)?.toInt() ??
          0;
      final completion =
          (usage['completion_tokens'] as num?)?.toInt() ??
          (usage['output_tokens'] as num?)?.toInt() ??
          0;
      final promptDetails = usage['prompt_tokens_details'];
      final completionDetails = usage['completion_tokens_details'];
      final cached =
          (usage['prompt_cache_hit_tokens'] as num?)?.toInt() ??
          (promptDetails is Map
              ? (promptDetails['cached_tokens'] as num?)?.toInt()
              : null) ??
          (usage['cache_read_input_tokens'] as num?)?.toInt() ??
          0;
      final cacheCreation =
          (usage['cache_creation_input_tokens'] as num?)?.toInt() ?? 0;
      final reasoning = completionDetails is Map
          ? (completionDetails['reasoning_tokens'] as num?)?.toInt() ?? 0
          : 0;
      if (prompt > 0 || completion > 0 || cached > 0 || cacheCreation > 0) {
        events.add(
          UsageReport(
            promptTokens: prompt,
            completionTokens: completion,
            cachedTokens: cached,
            reasoningTokens: reasoning,
            cacheCreationTokens: cacheCreation,
            finishReason: finishReason,
          ),
        );
      }
    }
    return events;
  }

  /// 流中错误帧识别（保留 code/type/message，供内容审查快速失败与瞬态错误重试判断）
  static InStreamErrorDetail? extractInStreamErrorDetail(String payload) {
    dynamic decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded.containsKey('choices')) return null;
    final err = decoded['error'];
    if (err == null) return null;
    if (err is Map) {
      final code = err['code']?.toString().trim();
      final type = err['type']?.toString().trim();
      final rawMsg = err['message']?.toString().trim();
      final msg = (rawMsg != null && rawMsg.isNotEmpty)
          ? rawMsg
          : err.toString();
      return InStreamErrorDetail(
        code: (code == null || code.isEmpty) ? null : code,
        type: (type == null || type.isEmpty) ? null : type,
        message: msg,
      );
    }
    return InStreamErrorDetail(message: err.toString());
  }

  /// 流中错误帧识别：`{"error": ...}` 且无 choices
  static String? extractInStreamError(String payload) =>
      extractInStreamErrorDetail(payload)?.message;
}

class InStreamErrorDetail {
  const InStreamErrorDetail({
    this.code,
    this.type,
    required this.message,
  });

  final String? code;
  final String? type;
  final String message;
}

class _TransientStreamRetrySignal implements Exception {
  const _TransientStreamRetrySignal(this.reason);
  final String reason;
}
