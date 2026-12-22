import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/account_api.dart';
import '../auth/server_models.dart';
import '../i18n/i18n.dart';
import '../ui/predictive_dialog_route.dart';
import '../ui/press_scale.dart';

// 用户协议 + 隐私政策弹窗（从 auth/user_agreement.dart 与 auth/privacy_policy.dart 合并：
// 二者共享 UserAgreement/弹窗骨架，合并后消除文件级相互依赖，也不再让 auth 域依赖 UI 层）。

const kUserAgreementDefaultContent = '''一、协议范围
本协议适用于弦予音乐客户端账号系统及相关云端同步、资料管理、统计上报、风控安全服务。用户注册、登录或继续使用账号功能，即表示已阅读并同意本协议。

二、账号注册与使用
请使用真实、有效的邮箱完成注册，并妥善保管账号、密码和邮箱验证码。因主动泄露、共享账号或使用非官方客户端造成的损失，由用户自行承担。

三、本地数据读取说明
为提供账号登录、设备安全识别、播放统计、同步和故障排查功能，账号系统可能读取或生成以下本地数据：本机设备标识、客户端版本、操作系统版本、设备厂商与型号、登录状态凭证、用户主动上传的头像、本地收藏、歌单、播放历史、听歌时长等音乐使用数据，以及软件运行错误日志。上述数据仅用于账号服务、安全风控、功能同步、异常定位和产品维护。

四、数据上报与安全
客户端启动、登录、注册、搜索、播放统计、错误反馈等行为可能向服务器上报必要信息，包括设备ID、IP地址、账号ID、客户端版本、操作系统版本、设备厂商、设备型号、行为时间和必要的请求参数。为便于准确排查和定位问题，提交问题反馈或错误日志时，客户端还会一并上报当前设备的具体厂商、型号及系统版本等详细信息（例如手机厂商与机型、系统版本号；桌面端操作系统版本与设备型号）。我们将尽合理努力保护数据安全，不会主动出售用户个人信息。

五、禁止行为
不得利用账号系统进行恶意攻击、批量注册、刷量、破解、逆向、绕过限制、上传违法违规内容、干扰服务器稳定性或侵犯他人权益。发现异常行为时，平台有权限制、封禁账号或设备。

六、封禁与申诉
若账号或设备因违反协议、安全风控或恶意行为被封禁，登录时将提示封禁状态及原因。如认为处理有误，可联系管理员并提供账号、设备ID及相关说明进行核查。

七、协议更新
平台可根据功能调整、安全要求或法律合规需要更新本协议。更新后继续使用账号功能，视为接受更新后的协议内容。''';

const kUserAgreementDefaultTitle = '弦予音乐用户协议';

Future<UserAgreement> fetchUserAgreement(WidgetRef ref) async {
  try {
    final a = await ref.read(accountApiProvider).getUserAgreement();
    return UserAgreement(
      title: a.title.trim().isNotEmpty
          ? a.title.trim()
          : kUserAgreementDefaultTitle,
      content: a.content.trim().isNotEmpty
          ? a.content.trim()
          : kUserAgreementDefaultContent,
    );
  } catch (_) {
    return const UserAgreement(
      title: kUserAgreementDefaultTitle,
      content: kUserAgreementDefaultContent,
    );
  }
}

class UserAgreementCheckbox extends ConsumerStatefulWidget {
  const UserAgreementCheckbox({
    super.key,
    this.initialAgreed = false,
    required this.onChanged,
    this.textAlign = TextAlign.left,
  });

  final bool initialAgreed;
  final ValueChanged<bool> onChanged;
  final TextAlign textAlign;

  @override
  ConsumerState<UserAgreementCheckbox> createState() =>
      _UserAgreementCheckboxState();
}

class _UserAgreementCheckboxState extends ConsumerState<UserAgreementCheckbox> {
  late bool _agreed = widget.initialAgreed;
  UserAgreement? _agreement;
  bool _loading = false;

  void _setAgreed(bool v) {
    if (_agreed == v) return;
    _agreed = v;
    widget.onChanged(v);
  }

  Future<void> _openModal() async {
    if (_loading) return;
    setState(() => _loading = true);
    final agreement = _agreement ??= await fetchUserAgreement(ref);
    if (!mounted) return;
    setState(() => _loading = false);
    final ok = await showUserAgreementModal(
      context: context,
      agreement: agreement,
    );
    if (!mounted) return;
    if (ok) {
      _setAgreed(true);
    } else {
      _setAgreed(false);
    }
  }

  Future<void> _openPrivacyModal() async {
    final ok = await showPrivacyPolicyModal(context: context);
    if (!mounted) return;
    if (ok) _setAgreed(true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final linkStyle = TextStyle(
      color: scheme.primary,
      fontWeight: FontWeight.w600,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Transform.translate(
          offset: const Offset(-8, 2),
          child: Checkbox(
            value: _agreed,
            activeColor: scheme.primary,
            onChanged: (v) {
              if (v == true) {
                _openModal();
              } else {
                _setAgreed(false);
              }
            },
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: tr('我已阅读并同意')),
                  const TextSpan(text: ' '),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: PressableScale(
                      child: GestureDetector(
                        onTap: _openModal,
                        child: Text(
                          '《${tr(kUserAgreementDefaultTitle)}》',
                          style: linkStyle,
                        ),
                      ),
                    ),
                  ),
                  TextSpan(text: ' ${tr('和')} '),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: PressableScale(
                      child: GestureDetector(
                        onTap: _openPrivacyModal,
                        child: Text(
                          '《${tr(kPrivacyPolicyDefaultTitle)}》',
                          style: linkStyle,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              textAlign: widget.textAlign,
            ),
          ),
        ),
      ],
    );
  }
}

/// 协议类弹窗的 insetPadding：大屏（平板横屏）上限制弹窗最大宽度，
/// 避免内容被拉满整屏；小屏尺寸不超过默认的 40 边距，表现不变。
EdgeInsets agreementDialogInsetPadding(
  BuildContext context, {
  double maxWidth = 560,
}) {
  final screenW = MediaQuery.sizeOf(context).width;
  return EdgeInsets.symmetric(
    horizontal: math.max(40.0, (screenW - maxWidth) / 2),
    vertical: 24,
  );
}

Future<bool> showUserAgreementModal({
  required BuildContext context,
  required UserAgreement agreement,
  bool requireScrollToBottom = true,
}) {
  return showPredictiveDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AgreementDialog(
      agreement: agreement,
      requireScrollToBottom: requireScrollToBottom,
    ),
  ).then((v) => v ?? false);
}

class _AgreementDialog extends StatefulWidget {
  const _AgreementDialog({
    required this.agreement,
    required this.requireScrollToBottom,
  });

  final UserAgreement agreement;
  final bool requireScrollToBottom;

  @override
  State<_AgreementDialog> createState() => _AgreementDialogState();
}

class _AgreementDialogState extends State<_AgreementDialog> {
  final _scroll = ScrollController();
  bool _atEnd = false;

  @override
  void initState() {
    super.initState();
    _atEnd = !widget.requireScrollToBottom;
    if (_atEnd) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refresh();
      _scroll.addListener(_onScroll);
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final el = _scroll.position;
    if (!el.hasContentDimensions) return;
    final atEnd =
        el.maxScrollExtent <= 0 || el.pixels >= el.maxScrollExtent - 6;
    if (_atEnd != atEnd) setState(() => _atEnd = atEnd);
  }

  void _refresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final el = _scroll.position;
      if (!el.hasContentDimensions) {
        setState(() => _atEnd = true);
        return;
      }
      setState(
        () => _atEnd =
            el.maxScrollExtent <= 0 || el.pixels >= el.maxScrollExtent - 6,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enable = widget.requireScrollToBottom ? _atEnd : true;
    return AlertDialog(
      insetPadding: agreementDialogInsetPadding(context),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      contentPadding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      title: Row(
        children: [
          Icon(Icons.description_outlined, size: 22, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.agreement.title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: 320,
        child: Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              widget.agreement.content,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
      actions: [
        PressableScale(
          child: TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
        ),
        PressableScale(
          child: FilledButton(
            onPressed: enable ? () => Navigator.of(context).pop(true) : null,
            child: Text(
              widget.requireScrollToBottom && !_atEnd ? tr('请滚动至底部') : tr('同意'),
            ),
          ),
        ),
      ],
    );
  }
}

const kPrivacyPolicyDefaultTitle = '弦予音乐隐私政策';

const kPrivacyPolicyUrl = 'https://xianyumusic.cn/privacy.html';

const kPrivacyConsentPrefKey = 'privacy_policy_agreed_v1';

const kPrivacyConsentFingerprintKey = 'privacy_policy_agreed_fp';

const kPrivacyPolicyDefaultUpdatedAt = '2026-09-04';

const kPrivacyPolicyDefaultContent =
    '''
弦予音乐（以下简称"本软件"）由个人开发者维护。我们深知个人信息对你的重要性，并会按照本政策收集、使用和保护你的信息。请在使用前仔细阅读本政策。

一、我们收集的信息
· 账号信息：注册弦予号时收集邮箱地址、昵称、头像与密码。密码经不可逆加密后存储，我们无法看到明文。
· 使用统计：为你提供听歌统计、听歌排行等功能时，收集聚合后的收听时长、收听次数等统计数据。
· 收藏与歌单：你主动创建或收藏的歌单、歌曲信息，用于云端同步。
· 反馈与错误日志：你主动提交反馈时，可选择附带错误日志与设备信息（设备型号、操作系统版本），仅用于定位和修复问题。
· 内测资格：申请内测时收集设备标识信息，用于内测名单管理。

二、本地数据
你的本地音乐文件、播放记录、设置与自定义插件仅存储在你的设备上。未经你的主动操作（如提交反馈、登录同步），这些数据不会离开你的设备。

三、信息的使用
· 创建与管理账号、提供云端同步与统计功能；
· 定位与修复软件问题、改进产品体验；
· 我们不将你的个人信息用于广告投放，不向任何第三方出售你的个人信息。

四、第三方服务说明
· 本软件支持加载第三方开发者提供的音源插件。插件向你选择的第三方在线服务发起请求、获取内容的行为由插件自身完成，请你自行评估所安装插件的可信度。
· 本软件官网与更新服务由开发者自托管的服务器提供，仅用于分发软件与提供 API 服务。

五、数据存储与安全
云端数据存储于受访问控制保护的服务器数据库中，密码等敏感信息经加密处理。我们采取合理的技术手段防止数据被未经授权地访问、泄露或篡改，但互联网环境不存在绝对安全，请妥善保管你的账号凭据。

六、你的权利
· 在软件内随时修改昵称、头像等账号资料；
· 清除本地数据：卸载软件或清除应用数据即可删除全部本地信息；
· 注销账号或删除云端数据：可通过软件内反馈入口或下述联系方式提出申请，我们将在核实后处理。

七、未成年人保护
本软件不面向未满 14 周岁的儿童单独收集个人信息。若你未满 14 周岁，请在监护人陪同下阅读本政策并在征得监护人同意后使用本软件。

八、政策更新
本政策可能随软件功能更新而不时修订，修订后的版本将在本页面发布并更新日期。继续使用本软件即视为接受更新后的政策。

九、联系我们
如对本政策有任何疑问、意见或投诉，可通过以下渠道联系我们：
· 软件内「反馈」入口（可附带日志与设备信息）
· GitHub Issues：github.com/TaXiaoQi/XianYu-Music-Desktop/issues
· 官方 QQ 群：https://qm.qq.com/q/P1sKHAAl6S

在线版本：$kPrivacyPolicyUrl
''';

Future<bool> showPrivacyPolicyModal({required BuildContext context}) {
  return showUserAgreementModal(
    context: context,
    agreement: const UserAgreement(
      title: kPrivacyPolicyDefaultTitle,
      content: kPrivacyPolicyDefaultContent,
    ),
  );
}

Future<bool> ensurePrivacyConsent(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final prefs = await SharedPreferences.getInstance();
  final agreedV1 = prefs.getBool(kPrivacyConsentPrefKey) ?? false;
  final remote = await container.read(accountApiProvider).fetchPrivacyPolicy();
  final remoteFp = remote == null ? '' : '${remote.id}_${remote.updatedAt}';
  final confirmedFp = prefs.getString(kPrivacyConsentFingerprintKey) ?? '';
  if (agreedV1 &&
      (remote == null || remoteFp.isEmpty || remoteFp == confirmedFp)) {
    return true;
  }
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black87,
    useSafeArea: false,
    builder: (_) => _PrivacyConsentDialog(remote: remote),
  ).then((v) => v ?? false);
  return ok;
}

class _PrivacyConsentDialog extends StatefulWidget {
  const _PrivacyConsentDialog({this.remote});

  final PrivacyPolicyRemote? remote;

  @override
  State<_PrivacyConsentDialog> createState() => _PrivacyConsentDialogState();
}

class _PrivacyConsentDialogState extends State<_PrivacyConsentDialog> {
  final _scroll = ScrollController();
  bool _atEnd = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refresh();
      _scroll.addListener(_onScroll);
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final el = _scroll.position;
    if (!el.hasContentDimensions) return;
    final atEnd =
        el.maxScrollExtent <= 0 || el.pixels >= el.maxScrollExtent - 6;
    if (_atEnd != atEnd) setState(() => _atEnd = atEnd);
  }

  void _refresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final el = _scroll.position;
      if (!el.hasContentDimensions) {
        setState(() => _atEnd = true);
        return;
      }
      setState(
        () => _atEnd =
            el.maxScrollExtent <= 0 || el.pixels >= el.maxScrollExtent - 6,
      );
    });
  }

  Future<void> _agree() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kPrivacyConsentPrefKey, true);
    final remote = widget.remote;
    if (remote != null) {
      await prefs.setString(
        kPrivacyConsentFingerprintKey,
        '${remote.id}_${remote.updatedAt}',
      );
      unawaitedConfirm(remote);
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  void unawaitedConfirm(PrivacyPolicyRemote remote) {
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(accountApiProvider).confirmPrivacyPolicy(remote);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final remote = widget.remote;
    final updatedAt = remote?.updatedAt ?? kPrivacyPolicyDefaultUpdatedAt;
    final content = remote?.content ?? kPrivacyPolicyDefaultContent;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        insetPadding: agreementDialogInsetPadding(context),
        titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        contentPadding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
        actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        title: Row(
          children: [
            Icon(Icons.privacy_tip_outlined, size: 22, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr(kPrivacyPolicyDefaultTitle),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    content,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.6,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '${tr('更新日期')}：$updatedAt',
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: 8,
            overflowSpacing: 4,
            children: [
              PressableScale(
                child: TextButton(
                  onPressed: () => SystemNavigator.pop(),
                  child: Text(
                    tr('不同意并退出'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              PressableScale(
                child: FilledButton(
                  onPressed: _atEnd ? _agree : null,
                  child: Text(
                    _atEnd ? tr('同意并继续') : tr('请滚动至底部'),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
