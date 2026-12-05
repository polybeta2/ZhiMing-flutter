import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../platform/background_keep_alive.dart';

enum AiTaskStatus { running, completed, failed, cancelled }

/// 全局可后台继续执行的 AI 任务快照（页面关闭或返回主界面后依然存活）。
class BackgroundAiTask {
  const BackgroundAiTask({
    required this.id,
    required this.key,
    required this.title,
    required this.detail,
    required this.status,
    required this.startedAt,
    required this.cancelToken,
    this.novelId,
    this.targetSection,
    this.targetChapterId,
    this.progress,
    this.errorMessage,
    this.finishedAt,
  });

  final String id;
  final String key;
  final String title;
  final String detail;
  final String? novelId;
  final int? targetSection;
  final String? targetChapterId;
  final AiTaskStatus status;
  final double? progress;
  final String? errorMessage;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final CancelToken cancelToken;

  bool get isRunning => status == AiTaskStatus.running;
  bool get isFinished => status != AiTaskStatus.running;

  BackgroundAiTask copyWith({
    String? title,
    String? detail,
    AiTaskStatus? status,
    double? progress,
    bool clearProgress = false,
    String? errorMessage,
    bool clearError = false,
    DateTime? finishedAt,
  }) {
    return BackgroundAiTask(
      id: id,
      key: key,
      title: title ?? this.title,
      detail: detail ?? this.detail,
      novelId: novelId,
      targetSection: targetSection,
      targetChapterId: targetChapterId,
      status: status ?? this.status,
      progress: clearProgress ? null : (progress ?? this.progress),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      startedAt: startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      cancelToken: cancelToken,
    );
  }
}

/// 供任务执行体汇报实时进度与感知外部取消的轻量句柄。
class AiTaskHandle {
  AiTaskHandle._({
    required this.id,
    required this.cancelToken,
    required this._onUpdate,
  });

  final String id;
  final CancelToken cancelToken;
  final void Function(String? title, String? detail, double? progress)
      _onUpdate;

  bool _manuallyCancelled = false;

  bool get isCancelled => _manuallyCancelled || cancelToken.isCancelled;

  void update({String? title, String? detail, double? progress}) {
    _onUpdate(title, detail, progress);
  }

  void _markCancelled() {
    _manuallyCancelled = true;
    if (!cancelToken.isCancelled) {
      cancelToken.cancel('用户已停止后台任务');
    }
  }
}

/// 应用内全局 AI 后台任务中心：
/// - 将耗时 API 请求的生命周期与局部页面 Widget 解耦，允许用户返回书架、切换标签或关闭弹窗；
/// - 与 [BackgroundKeepAliveService] 绑定，任务运行期间自动保持亮屏/后台活跃，全部完成后自动关闭保活；
/// - 最多保留 12 条最近记录避免无限增长。
class AiTaskCenter extends Notifier<List<BackgroundAiTask>> {
  static const _uuid = Uuid();
  static const int _maxHistory = 12;
  final Map<String, AiTaskHandle> _handles = {};

  @override
  List<BackgroundAiTask> build() => const [];

  BackgroundAiTask? activeByKey(String key) {
    for (final t in state) {
      if (t.key == key && t.isRunning) return t;
    }
    return null;
  }

  /// 注册并后台启动一个新的 AI 任务；若相同 [key] 已有任务在运行，则直接复用其 taskId 避免重复并发。
  String startTask({
    required String key,
    required String title,
    String detail = '正在连接模型…',
    String? novelId,
    int? targetSection,
    String? targetChapterId,
    CancelToken? externalCancelToken,
    required Future<void> Function(AiTaskHandle handle) runner,
  }) {
    final existing = activeByKey(key);
    if (existing != null) return existing.id;

    final id = _uuid.v4();
    final cancelToken = externalCancelToken ?? CancelToken();
    final task = BackgroundAiTask(
      id: id,
      key: key,
      title: title,
      detail: detail,
      novelId: novelId,
      targetSection: targetSection,
      targetChapterId: targetChapterId,
      status: AiTaskStatus.running,
      startedAt: DateTime.now(),
      cancelToken: cancelToken,
    );

    final next = [
      ...state.where((t) => t.key != key || t.isRunning),
      task,
    ];
    state = _trimmed(next);

    final handle = AiTaskHandle._(
      id: id,
      cancelToken: cancelToken,
      onUpdate: (newTitle, newDetail, newProgress) {
        _updateTask(
          id,
          (cur) => cur.isRunning
              ? cur.copyWith(
                  title: newTitle,
                  detail: newDetail,
                  progress: newProgress,
                )
              : cur,
        );
      },
    );
    _handles[id] = handle;

    unawaited(_runDetached(id, handle, runner));
    return id;
  }

  Future<void> _runDetached(
    String id,
    AiTaskHandle handle,
    Future<void> Function(AiTaskHandle handle) runner,
  ) async {
    await BackgroundKeepAliveService.instance.acquire();
    try {
      await runner(handle);
      if (handle.isCancelled) {
        _updateTask(
          id,
          (cur) => cur.isRunning
              ? cur.copyWith(
                  status: AiTaskStatus.cancelled,
                  detail: '已停止',
                  finishedAt: DateTime.now(),
                )
              : cur,
        );
      } else {
        _updateTask(
          id,
          (cur) => cur.isRunning
              ? cur.copyWith(
                  status: AiTaskStatus.completed,
                  detail: '已完成',
                  progress: 1.0,
                  finishedAt: DateTime.now(),
                )
              : cur,
        );
      }
    } catch (e) {
      final isCancel =
          handle.isCancelled || (e is DioException && CancelToken.isCancel(e));
      _updateTask(
        id,
        (cur) => cur.isRunning
            ? cur.copyWith(
                status: isCancel
                    ? AiTaskStatus.cancelled
                    : AiTaskStatus.failed,
                detail: isCancel ? '已停止' : '执行失败',
                errorMessage: isCancel ? null : '$e',
                finishedAt: DateTime.now(),
              )
            : cur,
      );
    } finally {
      _handles.remove(id);
      await BackgroundKeepAliveService.instance.release();
    }
  }

  void _updateTask(
    String id,
    BackgroundAiTask Function(BackgroundAiTask cur) transform,
  ) {
    final idx = state.indexWhere((t) => t.id == id);
    if (idx < 0) return;
    final updated = transform(state[idx]);
    if (identical(updated, state[idx])) return;
    final copy = [...state];
    copy[idx] = updated;
    state = copy;
  }

  void cancelTask(String id) {
    _handles[id]?._markCancelled();
    _updateTask(
      id,
      (cur) => cur.isRunning
          ? cur.copyWith(
              status: AiTaskStatus.cancelled,
              detail: '正在停止…',
            )
          : cur,
    );
  }

  void cancelByKey(String key) {
    final hit = activeByKey(key);
    if (hit != null) cancelTask(hit.id);
  }

  void dismissTask(String id) {
    final hit = state.where((t) => t.id == id).firstOrNull;
    if (hit == null || hit.isRunning) return;
    state = state.where((t) => t.id != id).toList();
  }

  void clearFinished() {
    state = state.where((t) => t.isRunning).toList();
  }

  static List<BackgroundAiTask> _trimmed(List<BackgroundAiTask> items) {
    if (items.length <= _maxHistory) return items;
    final running = items.where((t) => t.isRunning).toList();
    final finished = items.where((t) => t.isFinished).toList();
    final keepFinished = (_maxHistory - running.length).clamp(0, _maxHistory);
    final trimmedFinished = finished.length > keepFinished
        ? finished.sublist(finished.length - keepFinished)
        : finished;
    return [...trimmedFinished, ...running];
  }
}

final aiTaskCenterProvider =
    NotifierProvider<AiTaskCenter, List<BackgroundAiTask>>(AiTaskCenter.new);

/// 供任务中心跳转目标作品工作台的精确标签与章节导航事件。
class WorkspaceNavigationRequest {
  const WorkspaceNavigationRequest({
    required this.nonce,
    required this.novelId,
    this.section,
    this.chapterId,
  });

  final int nonce;
  final String novelId;
  final int? section;
  final String? chapterId;
}

class WorkspaceNavigationNotifier
    extends Notifier<WorkspaceNavigationRequest?> {
  int _seq = 0;

  @override
  WorkspaceNavigationRequest? build() => null;

  void request({
    required String novelId,
    int? section,
    String? chapterId,
  }) {
    state = WorkspaceNavigationRequest(
      nonce: ++_seq,
      novelId: novelId,
      section: section,
      chapterId: chapterId,
    );
  }
}

final workspaceNavigationRequestProvider = NotifierProvider<
  WorkspaceNavigationNotifier,
  WorkspaceNavigationRequest?
>(WorkspaceNavigationNotifier.new);
