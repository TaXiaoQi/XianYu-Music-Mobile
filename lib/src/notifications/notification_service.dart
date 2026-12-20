import 'package:xianyu_music_mobile/src/widgets/predictive_dialog_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/account_api.dart';
import '../auth/auth_provider.dart';
import '../auth/server_models.dart';
import '../core/application_logger.dart';
import '../core/safe_image_cache.dart';
import '../i18n/i18n.dart';
import '../widgets/press_scale.dart';

const _announcementDismissedKey = 'announcement_dismissed_id';

class NotificationService {
  NotificationService(this._ref);
  final Ref _ref;

  AccountApi get _api => _ref.read(accountApiProvider);

  bool _checking = false;
  bool _listenResetShown = false;

  void resetListenResetNoticeForDebug() => _listenResetShown = false;

  Future<void> checkOnStartup(BuildContext context) async {
    if (_checking) return;
    _checking = true;
    try {
      // 等凭据恢复落定再查：恢复完成前 user 尚未就绪，会漏查登录用户的通知
      await _ref.read(authProvider.notifier).whenRestored;
      if (!context.mounted) return;
      final ann = await _api.fetchAnnouncement();
      if (ann != null && !await _isAnnouncementDismissed(ann)) {
        if (!context.mounted) return;
        await _showAnnouncementDialog(context, ann);
        return;
      }
      final notifications = await _api.getMyFeedbackNotifications();
      if (notifications.isNotEmpty && context.mounted) {
        await _showFeedbackNotificationDialog(context, notifications.first);
        return;
      }
      final nicknameNotices = await _api.getNicknameChangeNotices();
      if (nicknameNotices.isNotEmpty && context.mounted) {
        await _showNicknameChangeDialog(context, nicknameNotices.first);
        return;
      }
      if (!context.mounted) return;
      await showPendingListenResetNotice(context);
    } finally {
      _checking = false;
    }
  }

  Future<void> showPendingListenResetNotice(BuildContext context) async {
    if (_listenResetShown) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final resetAt = prefs.getInt('pending_listen_reset_at') ?? 0;
      final reason = prefs.getString('pending_listen_reset_reason') ?? '';
      if (resetAt <= 0 || reason.isEmpty) return;
      if (!context.mounted) return;
      _listenResetShown = true;
      await _showListenResetDialog(context, resetAt, reason);
      await prefs.remove('pending_listen_reset_at');
      await prefs.remove('pending_listen_reset_reason');
    } catch (e) {
      AppLog.warn('notify', '展示听歌重置通知失败: $e');
    }
  }

  Future<void> _showListenResetDialog(
    BuildContext context,
    int resetAt,
    String reason,
  ) {
    final date = DateTime.fromMillisecondsSinceEpoch(resetAt * 1000);
    final content =
        tr('您的累计听歌时长已被清理，将从零开始重新累计。\n\n') +
        tr('清除原因：{reason}', {'reason': reason.isEmpty ? tr('（未填写）') : reason});
    return showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NotificationDialog(
        title: tr('听歌时长已被清理'),
        content: content,
        type: 'warning',
        date: _formatDate(_pad(date)),
      ),
    );
  }

  String _pad(DateTime d) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${pad(d.month)}-${pad(d.day)}';
  }

  Future<bool> _isAnnouncementDismissed(Announcement ann) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_announcementDismissedKey) == _fingerprint(ann);
    } catch (_) {
      return false;
    }
  }

  Future<void> _dismissAnnouncement(Announcement ann) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_announcementDismissedKey, _fingerprint(ann));
    } catch (e) {
      AppLog.debug('notify', '记录公告已读状态失败: $e');
    }
  }

  String _fingerprint(Announcement ann) => '${ann.id}_${ann.updatedAt}';

  Future<void> showAnnouncementForDebug(BuildContext context) async {
    final ann = Announcement(
      id: 'debug-announcement',
      title: tr('公告展示框'),
      content:
          tr('这是一条调试用的公告内容，用于验证公告弹窗的展示效果。\n\n') +
          tr('公告支持多行文本、日期与类型样式（info / warning）。'),
      type: 'info',
      date: '2026-08-26',
    );
    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NotificationDialog(
        title: ann.title,
        content: ann.content,
        type: ann.type,
        date: ann.date,
      ),
    );
  }

  Future<void> _showAnnouncementDialog(
    BuildContext context,
    Announcement ann,
  ) async {
    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NotificationDialog(
        title: ann.title,
        content: ann.content,
        type: ann.type,
        date: ann.date,
      ),
    );
    await _api.confirmAnnouncement(ann);
    await _dismissAnnouncement(ann);
  }

  Future<void> _showFeedbackNotificationDialog(
    BuildContext context,
    FeedbackNotification item,
  ) async {
    final isRejected = item.status == 'rejected';
    final operator = item.repliedBy.isNotEmpty
        ? item.repliedBy
        : (item.assignee.isNotEmpty ? item.assignee : tr('管理员'));
    final reason = isRejected ? item.rejectReason : item.resolveNote;
    final reasonLabel = isRejected ? tr('拒绝理由') : tr('完成说明');
    final content =
        tr('您提交的反馈「{title}」', {
          'title': item.title.isEmpty ? tr('无标题') : item.title,
        }) +
        tr('{status}。\n\n', {'status': isRejected ? tr('已被拒绝') : tr('已处理完成')}) +
        tr('处理管理员：{operator}\n', {'operator': operator}) +
        tr('{label}：{reason}', {
          'label': reasonLabel,
          'reason': reason.isEmpty ? tr('（无说明）') : reason,
        });
    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NotificationDialog(
        title: isRejected ? tr('反馈已被拒绝') : tr('反馈处理完成'),
        content: content,
        type: isRejected ? 'warning' : 'info',
        date: _formatDate(item.repliedAt),
        images: isRejected ? const [] : item.resolveImages,
      ),
    );
    await _api.confirmFeedbackNotification(item.id);
  }

  String _formatDate(String value) {
    if (value.isEmpty) return '';
    final d = DateTime.tryParse(value);
    if (d == null) return value;
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${pad(d.month)}-${pad(d.day)}';
  }

  Future<void> _showNicknameChangeDialog(
    BuildContext context,
    NicknameChangeNotice notice,
  ) async {
    final content =
        tr('管理员已将您的昵称修改为「{nickname}」。\n\n', {'nickname': notice.newNickname}) +
        tr('原昵称：{old}\n', {
          'old': notice.oldNickname.isEmpty ? '-' : notice.oldNickname,
        }) +
        tr('修改原因：{reason}', {
          'reason': notice.reason.isEmpty ? tr('（未填写）') : notice.reason,
        });
    await showPredictiveDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _NotificationDialog(
        title: tr('昵称已被修改'),
        content: content,
        type: 'info',
        date: _formatDate(notice.createdAt),
      ),
    );
    await _api.confirmNicknameChangeNotice(notice.id);
    await _ref
        .read(authProvider.notifier)
        .updateNicknameLocally(notice.newNickname);
  }
}

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService(ref),
);

class _NotificationDialog extends StatelessWidget {
  const _NotificationDialog({
    required this.title,
    required this.content,
    this.type = 'info',
    this.date = '',
    this.images = const [],
  });
  final String title;
  final String content;
  final String type;
  final String date;
  final List<String> images;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isWarning = type == 'warning';
    final accent = isWarning ? const Color(0xFFB45309) : scheme.primary;
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            isWarning ? Icons.warning_amber : Icons.campaign,
            color: accent,
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (date.isNotEmpty) ...[
              Text(date, style: TextStyle(fontSize: 12, color: scheme.outline)),
              const SizedBox(height: 8),
            ],
            Text(content, style: const TextStyle(fontSize: 14, height: 1.6)),
            if (images.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final url in images)
                    PressableScale(
                      pressScale: 0.92,
                      child: GestureDetector(
                        onTap: () => _showImageViewer(context, url),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image(
                            image: safeImageProvider(url),
                            width: 90,
                            height: 90,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              width: 90,
                              height: 90,
                              color: scheme.surfaceContainerHighest,
                              child: Icon(
                                Icons.broken_image,
                                color: scheme.outline,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        PressableScale(
          pressScale: 0.92,
          child: FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('知道了')),
          ),
        ),
      ],
    );
  }

  void _showImageViewer(BuildContext context, String url) {
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image(
                image: safeImageProvider(url),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
