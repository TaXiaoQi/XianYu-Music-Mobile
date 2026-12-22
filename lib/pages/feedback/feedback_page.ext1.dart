part of 'feedback_page.dart';

extension _FeedbackPageStatePart1 on _FeedbackPageState {
  Future<void> _addAttachment(List<_FeedbackAttachment> target) async {
    if (_pickingAttachment || _submitting) return;
    final remaining = _FeedbackPageState._maxImages - target.length;
    if (remaining <= 0) {
      _toast(tr('最多上传 {n} 个附件', {'n': _FeedbackPageState._maxImages}));
      return;
    }
    _setState(() => _pickingAttachment = true);
    try {
      final choice = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: Text(tr('图片'), style: const TextStyle(fontSize: 15)),
                onTap: () => Navigator.pop(ctx, 'image'),
              ),
              ListTile(
                leading: const Icon(Icons.gif_outlined),
                title: Text(tr('GIF 动图'), style: const TextStyle(fontSize: 15)),
                onTap: () => Navigator.pop(ctx, 'gif'),
              ),
              ListTile(
                leading: const Icon(Icons.videocam_outlined),
                title: Text(
                  tr('视频（MP4）'),
                  style: const TextStyle(fontSize: 15),
                ),
                onTap: () => Navigator.pop(ctx, 'video'),
              ),
            ],
          ),
        ),
      );
      if (!mounted || choice == null) return;
      switch (choice) {
        case 'gif':
          await _pickGif(target);
        case 'video':
          await _pickVideo(target);
        default:
          await _pickImages(target);
      }
    } catch (_) {
      if (mounted) _toast(tr('图片处理失败'));
    } finally {
      if (mounted) _setState(() => _pickingAttachment = false);
    }
  }

  Future<void> _pickImages(List<_FeedbackAttachment> target) async {
    final files = await ImagePicker().pickMultiImage(
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (files.isEmpty || !mounted) return;
    for (final file in files) {
      if (!mounted) return;
      if (target.length >= _FeedbackPageState._maxImages) break;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 8 * 1024 * 1024) {
        _toast(tr('图片超过 8MB，已跳过'));
        continue;
      }
      final jpeg = await compute(_compressFeedbackImage, bytes);
      if (!mounted) return;
      if (jpeg == null) {
        _toast(tr('图片处理失败'));
        continue;
      }
      if (target.length >= _FeedbackPageState._maxImages) break;
      _setState(
        () => target.add(_FeedbackAttachment(mime: 'image/jpeg', bytes: jpeg)),
      );
    }
  }

  /// GIF 不压缩直接上传：选图时不可带 maxWidth/imageQuality，否则会被重编码杀掉动画
  Future<void> _pickGif(List<_FeedbackAttachment> target) async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (!_isGifBytes(bytes)) {
      _toast(tr('请选择 GIF 动图'));
      return;
    }
    if (bytes.length > _FeedbackPageState._maxGifBytes) {
      _toast(tr('GIF 超过 8MB，请换一张'));
      return;
    }
    if (target.length >= _FeedbackPageState._maxImages) {
      _toast(tr('最多上传 {n} 个附件', {'n': _FeedbackPageState._maxImages}));
      return;
    }
    _setState(
      () => target.add(_FeedbackAttachment(mime: 'image/gif', bytes: bytes)),
    );
  }

  /// 视频原样上传：仅 MP4（服务端按 ftyp magic 校验），客户端按字节预检
  Future<void> _pickVideo(List<_FeedbackAttachment> target) async {
    final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (!_isMp4Bytes(bytes)) {
      _toast(tr('仅支持 MP4 视频'));
      return;
    }
    if (bytes.length > _FeedbackPageState._maxVideoBytes) {
      _toast(tr('视频超过 16MB，请压缩后再试'));
      return;
    }
    if (target.length >= _FeedbackPageState._maxImages) {
      _toast(tr('最多上传 {n} 个附件', {'n': _FeedbackPageState._maxImages}));
      return;
    }
    _setState(
      () => target.add(_FeedbackAttachment(mime: 'video/mp4', bytes: bytes)),
    );
  }

  Future<void> _submit() async {
    if (_submitting || _pickingAttachment) return;
    final content = _contentCtrl.text.trim();
    if (content.isEmpty) {
      _toast(tr('请填写反馈内容'));
      return;
    }
    if (content.length > 1000) {
      _toast(tr('内容不能超过 1000 字'));
      return;
    }
    final api = ref.read(accountApiProvider);
    final title = _feedbackType == 'suggestion' ? tr('功能建议') : tr('问题反馈');
    final isProblem = _feedbackType == 'problem';
    final allLogs = isProblem && _attachAllLogs
        ? formatAppLogExport(
            ref.read(applicationLogsProvider),
            onlyErrors: false,
          )
        : null;
    final attachments = [..._images];
    _setState(() => _submitting = true);
    try {
      final urls = attachments.isEmpty
          ? const <String>[]
          : await compute(_encodeFeedbackAttachments, attachments);
      if (!mounted) return;
      await api.submitFeedback(
        title: title,
        content: content,
        feedbackType: _feedbackType,
        allLogs: allLogs,
        images: urls,
      );
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      await _showDoneDialog(tr('反馈已提交，感谢您的支持'));
      if (!mounted) return;
      _setState(() {
        _contentCtrl.clear();
        _images.removeWhere(attachments.contains);
      });
    } catch (e) {
      if (!mounted) return;
      _toast(e is AuthException ? e.message : tr('提交失败'));
    } finally {
      if (mounted) _setState(() => _submitting = false);
    }
  }

  Future<void> _submitBeta() async {
    if (_submitting || _pickingAttachment) return;
    final reason = _betaCtrl.text.trim();
    if (reason.isEmpty) {
      _toast(tr('请填写内测申请理由'));
      return;
    }
    if (reason.length > 1000) {
      _toast(tr('内容不能超过 1000 字'));
      return;
    }
    final api = ref.read(accountApiProvider);
    final attachments = [..._betaImages];
    _setState(() => _submitting = true);
    try {
      final urls = attachments.isEmpty
          ? const <String>[]
          : await compute(_encodeFeedbackAttachments, attachments);
      if (!mounted) return;
      await api.submitFeedback(
        title: tr('内测申请'),
        content: reason,
        feedbackType: 'beta',
        images: urls,
      );
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      await _showDoneDialog(tr('申请已提交，请留意审核结果'));
      if (!mounted) return;
      _setState(() {
        _betaCtrl.clear();
        _betaImages.removeWhere(attachments.contains);
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e is AuthException ? e.message : tr('提交失败');
      if (msg.contains('正在审核')) {
        await _showDoneDialog(msg);
      } else {
        _toast(msg);
      }
    } finally {
      if (mounted) _setState(() => _submitting = false);
    }
  }

  Future<void> _checkBetaAccess() async {
    if (_betaAccessChecked) return;
    if (!ref.read(authProvider).isLoggedIn) return; // 未登录由登录提示兜底
    _betaAccessChecked = true;
    _setState(() => _betaAccessState = 'checking');
    try {
      final (allowed, pending) = await ref
          .read(accountApiProvider)
          .checkBetaAccess();
      if (!mounted) return;
      _setState(
        () => _betaAccessState = allowed
            ? 'allowed'
            : (pending ? 'pending' : 'denied'),
      );
    } catch (_) {
      if (!mounted) return;
      _setState(() => _betaAccessState = 'denied'); // 检测失败按无资格处理，正常展示申请表单
    }
  }

  Future<void> _showDoneDialog(String msg) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('提示')),
        content: Text(msg, style: const TextStyle(fontSize: 14, height: 1.5)),
        actions: [
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('确定')),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadMyFeedback() async {
    final auth = ref.read(authProvider);
    if (!auth.isLoggedIn) {
      _toast(tr('请先登录后再查看反馈'));
      return;
    }
    _setState(() => _loadingFeedback = true);
    try {
      final list = await ref.read(accountApiProvider).getMyFeedback();
      if (!mounted) return;
      _setState(() => _myFeedback = list);
    } catch (e) {
      if (!mounted) return;
      _toast(e is AuthException ? e.message : tr('获取反馈失败'));
    } finally {
      if (mounted) _setState(() => _loadingFeedback = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    showXianYuToast(context, msg, duration: const Duration(seconds: 2));
  }

  Widget _tabHost(bool floating, double dockedTop, Widget child) {
    if (floating) return Positioned.fill(child: RepaintBoundary(child: child));
    return Padding(
      padding: EdgeInsets.only(top: dockedTop),
      child: child,
    );
  }

  Widget _buildSubmitTab(BuildContext context, {double topInset = 0}) {
    final scheme = Theme.of(context).colorScheme;
    final auth = ref.watch(authProvider);
    final logs = ref.watch(applicationLogsProvider);
    if (!auth.isLoggedIn) {
      return _emptyHint(
        icon: Icons.lock_outline,
        text: tr('登录后即可提交反馈'),
        action: () => _toast(tr('请先登录')),
      );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 16 + topInset, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: appCardFill(context, ref),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                _typeButton('problem', tr('问题反馈')),
                _typeButton('suggestion', tr('功能建议')),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _contentCtrl,
            maxLines: 6,
            maxLength: 1000,
            decoration: InputDecoration(
              hintText: _feedbackType == 'suggestion'
                  ? tr('请描述你的功能建议…')
                  : tr('请描述你遇到的问题…'),
              filled: true,
              // 壁纸模式下用卡片感知填充，避免主题默认色变成不透明色块
              fillColor: appCardFill(context, ref),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          if (_feedbackType != 'beta') ...[
            const SizedBox(height: 8),
            Text(
              tr('可上传截图 / GIF / 视频（最多 {n} 个）', {
                'n': _FeedbackPageState._maxImages,
              }),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            _buildImageGrid(_images),
          ],
          if (_feedbackType == 'problem') ...[
            const SizedBox(height: 16),
            _buildLogOptions(context, scheme, logs),
          ],
          const SizedBox(height: 20),
          PressableScale(
            pressScale: 0.92,
            child: FilledButton(
              onPressed: _submitting || _pickingAttachment ? null : _submit,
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
                      tr('提交反馈'),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
