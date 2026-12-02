import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../animation/apple_modal.dart';
import '../l10n/app_localizations.dart';
import '../state/app_state.dart';
import '../theme/apple_design.dart';
import '../widgets/spring_buttons.dart';
import 'credential.dart';
import 'model.dart';

Future<void> showRitsuSettings(BuildContext context, AppState state) =>
    showAppleDialog<void>(
      context: context,
      builder: (_) => _ModelDialog(state: state),
    );

class _ModelDialog extends StatefulWidget {
  const _ModelDialog({required this.state});
  final AppState state;
  @override
  State<_ModelDialog> createState() => _ModelDialogState();
}

class _ModelDialogState extends State<_ModelDialog> {
  late final original = widget.state.ritsuConfig;
  late final endpoint = TextEditingController(text: original.endpoint);
  late final model = TextEditingController(text: original.model);
  late final window = TextEditingController(text: original.window.toString());
  final secret = TextEditingController();
  late var protocol = original.protocol;
  bool busy = true;
  bool _savedCredential = false;
  void _clearSavedCredential() {
    if (!_savedCredential) return;
    secret.clear();
    _savedCredential = false;
  }

  String? error;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (original.ready) {
        final key = await readRitsuKey(original.credentialId);
        if (mounted) {
          secret.text = key;
          _savedCredential = key.isNotEmpty;
        }
      }
    } catch (_) {
      error = '模型密钥读取失败。'; // i18n:key
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  void dispose() {
    endpoint.dispose();
    model.dispose();
    window.dispose();
    secret.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final limit = int.tryParse(window.text);
    if (limit == null || limit < 4096 || limit > 2000000) {
      setState(() => error = '上下文窗口须在 4096 到 2000000 之间。'); // i18n:key
      return;
    }
    final config = RitsuConfig(
      endpoint: endpoint.text.trim(),
      model: model.text.trim(),
      window: limit,
      protocol: protocol,
    );
    if (!config.ready) {
      setState(() => error = '请先配置模型端点和模型名称。');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.state.configureRitsu(config, secret.text.trim());
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = '模型配置保存失败。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppleSemanticColors.of(context);
    final text = theme.textTheme;
    final inputBorder = theme.inputDecorationTheme.enabledBorder;
    final decoration = InputDecoration(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      enabledBorder: inputBorder?.copyWith(
        borderSide: BorderSide(color: colors.separator),
      ),
      fillColor: colors.tertiaryFill,
    );

    Widget field(String label, Widget control, {String? help}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        ExcludeSemantics(child: Text(label, style: text.labelLarge)),
        Semantics(label: label, child: control),
        if (help != null)
          Text(
            help,
            style: text.bodySmall?.copyWith(color: colors.secondaryLabel),
          ),
      ],
    );

    final modelField = field(
      context.tr('模型名称'),
      TextField(
        controller: model,
        enabled: !busy,
        autocorrect: false,
        textInputAction: TextInputAction.next,
        decoration: decoration,
      ),
    );
    final windowField = field(
      context.tr('上下文窗口（token）'),
      TextField(
        controller: window,
        enabled: !busy,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.next,
        decoration: decoration,
      ),
    );

    return Dialog(
      constraints: const BoxConstraints(maxWidth: 520),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      backgroundColor: colors.secondaryGroupedBackground,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Row(
                    spacing: 12,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Icon(
                            Icons.tune_rounded,
                            color: colors.accent,
                            size: 21,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Semantics(
                          header: true,
                          namesRoute: true,
                          child: TrText('Ritsu 模型设置', style: text.titleLarge),
                        ),
                      ),
                    ],
                  ),
                  field(
                    context.tr('API 协议'),
                    SegmentedButton<RitsuProtocol>(
                      expandedInsets: EdgeInsets.zero,
                      showSelectedIcon: true,
                      style: SegmentedButton.styleFrom(
                        selectedBackgroundColor: colors.accentSoft,
                        selectedForegroundColor: colors.accent,
                        foregroundColor: colors.secondaryLabel,
                        side: BorderSide(color: colors.separator),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      segments: const [
                        ButtonSegment(
                          value: RitsuProtocol.openAI,
                          label: Text('OpenAI'),
                          tooltip: 'OpenAI Chat Completions',
                        ),
                        ButtonSegment(
                          value: RitsuProtocol.anthropic,
                          label: Text('Anthropic'),
                          tooltip: 'Anthropic Messages',
                        ),
                      ],
                      selected: {protocol},
                      onSelectionChanged: busy
                          ? null
                          : (selection) {
                              if (protocol == selection.single) return;
                              setState(() {
                                protocol = selection.single;
                                _clearSavedCredential();
                              });
                            },
                    ),
                  ),
                  field(
                    context.tr('API 端点'),
                    TextField(
                      controller: endpoint,
                      enabled: !busy,
                      onChanged: (_) => _clearSavedCredential(),
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: decoration.copyWith(
                        hintText: protocol == RitsuProtocol.openAI
                            ? 'https://api.openai.com/v1'
                            : 'https://api.anthropic.com/v1',
                      ),
                    ),
                    help: context.tr('可填完整请求地址。自定义基础路径以 / 结尾。'),
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final split =
                          width >= 420 &&
                          MediaQuery.textScalerOf(context).scale(14) <= 18;
                      return Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: split ? (width - 16) * .56 : width,
                            child: modelField,
                          ),
                          SizedBox(
                            width: split ? (width - 16) * .44 : width,
                            child: windowField,
                          ),
                        ],
                      );
                    },
                  ),
                  field(
                    'API Key',
                    TextField(
                      controller: secret,
                      enabled: !busy,
                      onChanged: (_) => _savedCredential = false,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: decoration.copyWith(
                        prefixIcon: const Icon(Icons.key_outlined, size: 18),
                      ),
                    ),
                    help: kIsWeb ? context.tr('网页端密钥仅在本次会话保留。') : null,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: colors.separator),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: TrText(
                        error!,
                        style: text.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    SpringTextButton(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      child: const TrText('取消'),
                    ),
                    SpringFilledButton(
                      onPressed: busy ? null : _save,
                      child: const TrText('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
