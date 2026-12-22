part of 'feedback_page.dart';

extension _FeedbackPageStatePart2 on _FeedbackPageState {
  Widget _buildBetaTab(BuildContext context, {double topInset = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(authProvider);
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可申请内测'),
        action: () => context.push('/account'),
        actionLabel: tr('去登录'),
      );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.science_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      '内测版本包含尚未正式发布的新功能，可能存在不稳定情况。提交申请后请留意审核结果，同意后你的设备将自动加入内测名单。',
                    ),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (_betaAccessState == 'checking')
            _betaBanner(
              tr('正在检测内测资格…'),
              const Color(0xFF6B7280),
              const Color(0x1A6B7280),
              leading: const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (_betaAccessState == 'allowed')
            _betaBanner(
              tr('当前设备已加入内测渠道，无需重复申请。'),
              const Color(0xFF16A34A),
              const Color(0x1A16A34A),
            )
          else if (_betaAccessState == 'pending')
            _betaBanner(
              tr('该设备的内测申请正在审核中，请耐心等待管理员审核，审核结果将以反馈回复通知。'),
              const Color(0xFFB45309),
              const Color(0x1AB45309),
            ),
          if (_betaAccessState == 'unknown' ||
              _betaAccessState == 'denied') ...[
            TextField(
              controller: _betaCtrl,
              maxLines: 6,
              maxLength: 1000,
              decoration: InputDecoration(
                hintText: tr('请填写内测申请理由…'),
                filled: true,
                fillColor: appCardFill(context, ref),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('可上传截图 / GIF / 视频（最多 {n} 个）', {
                'n': _FeedbackPageState._maxImages,
              }),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            _buildImageGrid(_betaImages),
            const SizedBox(height: 20),
            PressableScale(
              pressScale: 0.92,
              child: FilledButton(
                onPressed: _submitting || _pickingAttachment
                    ? null
                    : _submitBeta,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        tr('提交申请'),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _betaBanner(String text, Color color, Color bg, {Widget? leading}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 8)],
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, height: 1.5, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogOptions(
    BuildContext context,
    ColorScheme scheme,
    List<AppLogEntry> logs,
  ) {
    if (logs.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: appCardFill(context, ref),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Row(
              children: [
                Icon(Icons.troubleshoot, size: 16, color: scheme.primary),
                const SizedBox(width: 6),
                Text(
                  tr('附带诊断日志，便于定位问题'),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          // 透明 Material 直接作 ListTile 祖先：背景色 Container 包裹下
          // ListTile 断言「背景/水波纹不可见」并随重建刷屏
          Material(
            color: Colors.transparent,
            child: CheckboxListTile(
              dense: true,
              value: _attachAllLogs,
              title: Text(
                tr('全部日志（{n} 条）', {'n': logs.length}),
                style: const TextStyle(fontSize: 14),
              ),
              secondary: Icon(
                Icons.description_outlined,
                size: 20,
                color: scheme.primary,
              ),
              onChanged: (v) => _setState(() => _attachAllLogs = v ?? false),
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeButton(String type, String label) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _feedbackType == type;
    // 选中态与顶部 TabBar 同款：红字 + 底部红色下划线，不再用红色填充
    return Expanded(
      child: PressableScale(
        pressScale: 0.92,
        child: GestureDetector(
          onTap: () => _setState(() => _feedbackType = type),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    width: 2.5,
                    color: selected ? scheme.primary : Colors.transparent,
                  ),
                ),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildImageGrid(List<_FeedbackAttachment> images) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < images.length; i++)
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _attachmentThumb(images[i], scheme),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: PressableScale(
                  pressScale: 0.88,
                  child: GestureDetector(
                    onTap: (_submitting || _pickingAttachment)
                        ? null
                        : () => _setState(() => images.removeAt(i)),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        if (images.length < _FeedbackPageState._maxImages)
          PressableScale(
            pressScale: 0.92,
            child: GestureDetector(
              onTap: (_pickingAttachment || _submitting)
                  ? null
                  : () => _addAttachment(images),
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: appCardFill(context, ref),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: _pickingAttachment
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : Icon(
                        Icons.add_a_photo_outlined,
                        color: scheme.onSurfaceVariant,
                      ),
              ),
            ),
          ),
      ],
    );
  }

  /// 附件缩略图：视频无静帧可解，用图标占位；图片（含 GIF 动画）直接解码展示
  Widget _attachmentThumb(_FeedbackAttachment attachment, ColorScheme scheme) {
    if (attachment.mime.startsWith('video/')) {
      return Container(
        width: 80,
        height: 80,
        color: appCardFill(context, ref),
        child: Icon(Icons.videocam_outlined, color: scheme.onSurfaceVariant),
      );
    }
    return Image.memory(
      attachment.bytes,
      key: ValueKey(attachment),
      width: 80,
      height: 80,
      fit: BoxFit.cover,
      cacheWidth: 240,
      cacheHeight: 240,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => Container(
        width: 80,
        height: 80,
        color: appCardFill(context, ref),
        child: Icon(Icons.broken_image, color: scheme.outline),
      ),
    );
  }

  Widget _buildMyFeedbackTab(
    BuildContext context,
    AuthState auth, {
    double topInset = 0,
  }) {
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可查看反馈'),
        action: () => _toast(tr('请先登录')),
      );
    }
    if (_loadingFeedback) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_myFeedback.isEmpty) {
      return _emptyHint(
        icon: Icons.inbox_outlined,
        text: tr('暂无反馈记录'),
        action: _loadMyFeedback,
      );
    }
    return RefreshIndicator(
      onRefresh: _loadMyFeedback,
      child: ListView.separated(
        padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
        itemCount: _myFeedback.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final item = _myFeedback[index];
          return _FeedbackCard(
            item: item,
            onTap: () => _showFeedbackDetail(item),
          );
        },
      ),
    );
  }

  Widget _emptyHint({
    required IconData icon,
    required String text,
    required VoidCallback action,
    String? actionLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            text,
            style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          PressableScale(
            pressScale: 0.92,
            child: OutlinedButton(
              onPressed: action,
              child: Text(actionLabel ?? tr('刷新')),
            ),
          ),
        ],
      ),
    );
  }

  void _showFeedbackDetail(FeedbackItem item) {
    showPredictiveDialog<void>(
      context: context,
      builder: (ctx) => _FeedbackDetailDialog(item: item),
    );
  }
}
