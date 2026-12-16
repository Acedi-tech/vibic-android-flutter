import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_mode.dart';
import 'chats.dart';
import 'theme.dart';
import 'vibic_api.dart';

const _title = TextStyle(
  fontSize: 32,
  height: 39 / 32,
  fontWeight: FontWeight.bold,
);
const _hint = TextStyle(fontSize: 14, height: 18 / 14);
String _digits(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');

class AuthForm extends StatelessWidget {
  const AuthForm({
    required this.title,
    required this.subtitle,
    required this.fieldLabel,
    required this.field,
    required this.actions,
    this.fieldGap = 44,
    super.key,
  });

  final String title;
  final String subtitle;
  final String fieldLabel;
  final Widget field;
  final List<Widget> actions;
  final double fieldGap;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final secondary = colors[VibicColor.loginSecondary];
    return ScreenFrame(
      child: LayoutBuilder(
        builder: (context, size) => ListView(
          padding: EdgeInsets.fromLTRB(
            24,
            math.min(89, size.maxHeight * .12),
            24,
            24,
          ),
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: _title.copyWith(color: colors[VibicColor.loginTitle]),
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: secondary, fontSize: 16, height: 1.25),
            ),
            SizedBox(height: fieldGap),
            Text(
              fieldLabel,
              style: TextStyle(
                color: secondary,
                fontSize: 13,
                height: 17 / 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            field,
            ...actions,
          ],
        ),
      ),
    );
  }
}

InputDecoration authFieldDecoration(
  BuildContext context, {
  String? hintText,
  String? errorText,
  String? prefixText,
  TextStyle? prefixStyle,
  double verticalPadding = 19,
}) {
  final colors = VibicPalette.of(context);
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: colors[VibicColor.codeOutline]),
  );
  return InputDecoration(
    hintText: hintText,
    hintStyle: TextStyle(color: colors[VibicColor.loginSecondary]),
    errorText: errorText,
    prefixText: prefixText,
    prefixStyle: prefixStyle,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    filled: true,
    fillColor: colors[VibicColor.loginSurface],
    contentPadding: EdgeInsets.symmetric(
      horizontal: 16,
      vertical: verticalPadding,
    ),
    border: outline,
    enabledBorder: outline,
    focusedBorder: outline.copyWith(
      borderSide: BorderSide(color: colors[VibicColor.loginTitle]),
    ),
  );
}

class AuthContinueButton extends StatelessWidget {
  const AuthContinueButton({
    required this.onPressed,
    required this.label,
    super.key,
  });

  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: colors[VibicColor.loginAction],
        foregroundColor: colors[VibicColor.onLoginAction],
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      onPressed: onPressed,
      child: Text(
        label,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _PhoneFormat extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var number = _digits(newValue.text);
    var caret = _digits(
      newValue.text.substring(
        0,
        newValue.selection.extentOffset.clamp(0, newValue.text.length),
      ),
    ).length;
    if (number.length == 11 &&
        (number.startsWith('7') || number.startsWith('8'))) {
      number = number.substring(1);
      caret--;
    }
    if (number.length > 10) return oldValue;
    final out = StringBuffer();
    var offset = 0;
    for (var i = 0; i < number.length; i++) {
      if (i == 3) out.write(' ');
      if (i == 6 || i == 8) out.write('-');
      out.write(number[i]);
      if (i < caret) offset = out.length;
    }
    return TextEditingValue(
      text: out.toString(),
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({this.api, this.onSignedIn, super.key})
    : _onDemoLogin = null;

  const LoginScreen.preview(ValueChanged<String> onLogin, {super.key})
    : assert(localDemoEnabled),
      api = null,
      onSignedIn = null,
      _onDemoLogin = onLogin;

  final ValueChanged<String>? _onDemoLogin;

  final VibicApi? api;
  final ValueChanged<VibicJson>? onSignedIn;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final phone = TextEditingController();
  bool invalid = false;
  bool sending = false;
  String? error;

  Future<void> submit() async {
    if (sending) return;
    final digits = _digits(phone.text);
    if (digits.length != 10) {
      setState(() => invalid = true);
      return;
    }
    FocusScope.of(context).unfocus();
    final number = '+7$digits';
    final displayPhone = '+7 ${phone.text}';
    final api = widget.api;
    var challenge = const SmsChallenge(retryAfter: 30, codeLength: 6);
    if (api != null) {
      setState(() {
        sending = true;
        error = null;
      });
      try {
        challenge = await api.sendCode(number);
      } on VibicProblem catch (problem) {
        if (mounted) setState(() => error = problem.message);
        return;
      } finally {
        if (mounted) setState(() => sending = false);
      }
    }
    if (!mounted) return;
    final verified = await Navigator.push<VibicJson>(
      context,
      MaterialPageRoute(
        builder: (_) => _CodeScreen(
          api: api,
          phone: number,
          displayPhone: displayPhone,
          challenge: challenge,
        ),
      ),
    );
    if (!mounted || verified == null) return;
    if (api != null) {
      widget.onSignedIn!(verified);
    } else if (localDemoEnabled && widget._onDemoLogin != null) {
      widget._onDemoLogin!(number);
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(builder: (_) => const ChatsScreen()),
      );
    }
  }

  @override
  void dispose() {
    phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final hint = _hint.copyWith(color: colors[VibicColor.loginSecondary]);
    const phoneStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 20,
      height: 24 / 20,
      letterSpacing: 0,
      fontVariations: [FontVariation('wght', 500)],
    );
    return AuthForm(
      title: 'Вход в Vibic',
      subtitle: 'Введите номер телефона',
      fieldLabel: 'Номер телефона',
      field: TextField(
        controller: phone,
        readOnly: sending,
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [_PhoneFormat()],
        onSubmitted: (_) => submit(),
        onChanged: (_) {
          if (invalid || error != null) {
            setState(() {
              invalid = false;
              error = null;
            });
          }
        },
        style: phoneStyle,
        decoration: authFieldDecoration(
          context,
          hintText: '999 000-00-00',
          prefixText: '+7 ',
          prefixStyle: phoneStyle,
          verticalPadding: 17,
          errorText: invalid ? 'Введите 10 цифр после +7' : error,
        ),
      ),
      actions: [
        const SizedBox(height: 14),
        Text(
          widget.api == null
              ? 'Демовход без отправки SMS.'
              : widget.api!.testStand
              ? 'Тестовый сервер HTTP. Используйте только тестовый номер.'
              : 'Отправим код подтверждения по SMS.',
          style: hint,
        ),
        const SizedBox(height: 40),
        AuthContinueButton(
          onPressed: sending ? null : submit,
          label: sending ? 'Отправляем код…' : 'Продолжить',
        ),
      ],
    );
  }
}

class _CodeScreen extends StatefulWidget {
  const _CodeScreen({
    required this.api,
    required this.phone,
    required this.displayPhone,
    required this.challenge,
  });
  final VibicApi? api;
  final String phone;
  final String displayPhone;
  final SmsChallenge challenge;
  @override
  State<_CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<_CodeScreen> {
  final code = TextEditingController();
  final focus = FocusNode();
  Timer? timer;
  late int remaining;
  late int codeLength;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    codeLength = widget.challenge.codeLength;
    startTimer(widget.challenge.retryAfter);
  }

  void startTimer(int seconds) {
    timer?.cancel();
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    remaining = seconds;
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(
        () => remaining = math.max(
          0,
          (deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil(),
        ),
      );
      if (remaining == 0) t.cancel();
    });
  }

  Future<void> changed(String value) async {
    if (busy) return;
    setState(() => error = null);
    if (value.length != codeLength) return;
    final api = widget.api;
    if (api == null) {
      if (value == '123456') {
        Navigator.pop(context, <String, dynamic>{});
      } else {
        setState(() => error = 'Неверный код. Попробуйте 123456.');
        code.selection = TextSelection(
          baseOffset: 0,
          extentOffset: value.length,
        );
      }
      return;
    }
    setState(() => busy = true);
    try {
      final user = await api.verifyCode(
        phone: widget.phone,
        code: value,
        platform: defaultTargetPlatform,
      );
      if (mounted) Navigator.pop(context, user);
    } on VibicProblem catch (problem) {
      if (!mounted) return;
      setState(() {
        error = problem.message;
        if (problem.code == 'code_expired') startTimer(0);
      });
      code.selection = TextSelection(baseOffset: 0, extentOffset: value.length);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resend() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final challenge =
          await widget.api?.sendCode(widget.phone) ??
          const SmsChallenge(retryAfter: 30, codeLength: 6);
      if (!mounted) return;
      setState(() {
        code.clear();
        codeLength = challenge.codeLength;
        startTimer(challenge.retryAfter);
      });
      focus.requestFocus();
    } on VibicProblem catch (problem) {
      if (!mounted) return;
      setState(() {
        error = problem.message;
        final retryAfter = problem.retryAfter;
        if (retryAfter != null) startTimer(retryAfter);
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    focus.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    final title = _title.copyWith(color: colors[VibicColor.loginTitle]);
    final hint = _hint.copyWith(color: colors[VibicColor.loginSecondary]);
    return PopScope(
      canPop: !busy,
      child: ScreenFrame(
        child: LayoutBuilder(
          builder: (context, size) => ListView(
            padding: EdgeInsets.fromLTRB(
              24,
              math.min(215, math.max(8, (size.maxHeight - 280) * .43)),
              24,
              16,
            ),
            children: [
              Center(child: Text('Введите код', style: title)),
              const SizedBox(height: 14),
              Center(
                child: Text(
                  widget.api == null
                      ? 'Демокод для номера'
                      : widget.api!.testStand
                      ? 'Код тестового сервера для номера'
                      : 'SMS отправлено на номер',
                  style: hint,
                ),
              ),
              const SizedBox(height: 6),
              Center(
                child: Text(
                  widget.displayPhone,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: colors[VibicColor.loginTitle],
                    fixedSize: const Size(174, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onPressed: busy ? null : () => Navigator.pop(context),
                  child: const Text('Изменить номер'),
                ),
              ),
              const SizedBox(height: 23),
              SizedBox(
                height: 58,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeSemantics(
                      child: Row(
                        children: [
                          for (var i = 0; i < codeLength; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Expanded(
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: colors[VibicColor.loginSurface],
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: error != null
                                        ? colors[VibicColor.error]
                                        : i == code.text.length
                                        ? colors[VibicColor.loginTitle]
                                        : colors[VibicColor.codeOutline],
                                    width: i == code.text.length ? 2 : 1,
                                  ),
                                ),
                                child:
                                    i == code.text.length &&
                                        !busy &&
                                        error == null
                                    ? Container(
                                        width: 2,
                                        height: 24,
                                        color: colors[VibicColor.loginTitle],
                                      )
                                    : Text(
                                        i < code.text.length
                                            ? code.text[i]
                                            : '',
                                        style: const TextStyle(fontSize: 22),
                                      ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Opacity(
                      opacity: 0,
                      alwaysIncludeSemantics: true,
                      child: TextField(
                        controller: code,
                        focusNode: focus,
                        autofocus: true,
                        readOnly: busy,
                        keyboardType: TextInputType.number,
                        autofillHints: const [AutofillHints.oneTimeCode],
                        decoration: InputDecoration(
                          labelText: codeLength == 6
                              ? 'Шестизначный код'
                              : 'Код из SMS',
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(codeLength),
                        ],
                        onChanged: changed,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (error != null || busy || widget.api == null)
                Center(
                  child: Text(
                    error ??
                        (widget.api == null
                            ? 'Тестовый код: 123456'
                            : busy
                            ? 'Проверяем код…'
                            : ''),
                    style: error != null
                        ? TextStyle(color: colors[VibicColor.error])
                        : hint,
                  ),
                ),
              Center(
                child: TextButton(
                  style: TextButton.styleFrom(
                    disabledForegroundColor: colors[VibicColor.loginSecondary],
                  ),
                  onPressed: remaining > 0 || busy ? null : resend,
                  child: Text(
                    remaining > 0
                        ? 'Отправить код снова через ${(remaining ~/ 60).toString().padLeft(2, '0')}:${(remaining % 60).toString().padLeft(2, '0')}'
                        : 'Запросить код снова',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
