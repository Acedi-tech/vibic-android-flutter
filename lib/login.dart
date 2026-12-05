import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chats.dart';
import 'theme.dart';

const _title = TextStyle(fontSize: 32, fontWeight: FontWeight.bold);
const _hint = TextStyle(fontSize: 14);
String _digits(String text) => text.replaceAll(RegExp(r'[^0-9]'), '');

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
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final phone = TextEditingController();
  bool invalid = false;

  Future<void> submit() async {
    if (_digits(phone.text).length != 10) {
      setState(() => invalid = true);
      return;
    }
    FocusScope.of(context).unfocus();
    final verified = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => _CodeScreen(phone: '+7 ${phone.text}')),
    );
    if (mounted && verified == true) {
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
    final title = _title.copyWith(color: colors[VibicColor.loginTitle]);
    final hint = _hint.copyWith(color: colors[VibicColor.secondaryText]);
    const phoneStyle = TextStyle(
      fontFamily: 'Inter',
      fontSize: 20,
      height: 24 / 20,
      letterSpacing: 0,
      fontVariations: [FontVariation('wght', 500)],
    );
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
            Center(child: Text('Вход в Vibic', style: title)),
            const SizedBox(height: 8),
            Center(
              child: Text(
                'Введите номер телефона',
                style: TextStyle(
                  color: colors[VibicColor.secondaryText],
                  fontSize: 16,
                ),
              ),
            ),
            const SizedBox(height: 44),
            Text('Номер телефона', style: hint),
            const SizedBox(height: 8),
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.telephoneNumberNational],
              inputFormatters: [_PhoneFormat()],
              onSubmitted: (_) => submit(),
              onChanged: (_) {
                if (invalid) setState(() => invalid = false);
              },
              style: phoneStyle,
              decoration: InputDecoration(
                prefixText: '+7 ',
                prefixStyle: phoneStyle,
                floatingLabelBehavior: FloatingLabelBehavior.always,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 17,
                ),
                filled: true,
                fillColor: colors[VibicColor.surface],
                errorText: invalid ? 'Введите 10 цифр после +7' : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  gapPadding: 0,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('Демовход без отправки SMS.', style: hint),
            const SizedBox(height: 38),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: colors[VibicColor.loginAction],
                foregroundColor: colors[VibicColor.onLoginAction],
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              onPressed: submit,
              child: const Text(
                'Продолжить',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CodeScreen extends StatefulWidget {
  const _CodeScreen({required this.phone});
  final String phone;
  @override
  State<_CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<_CodeScreen> {
  final code = TextEditingController();
  final focus = FocusNode();
  Timer? timer;
  int remaining = 30;
  bool invalid = false;

  @override
  void initState() {
    super.initState();
    startTimer();
  }

  void startTimer() {
    timer?.cancel();
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    remaining = 30;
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

  void changed(String value) {
    if (value == '123456') {
      Navigator.pop(context, true);
      return;
    }
    setState(() => invalid = value.length == 6);
    if (invalid)
      code.selection = TextSelection(baseOffset: 0, extentOffset: value.length);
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
    final hint = _hint.copyWith(color: colors[VibicColor.secondaryText]);
    return ScreenFrame(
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
            const SizedBox(height: 10),
            Center(child: Text('Демокод для номера', style: hint)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                widget.phone,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Изменить номер'),
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              height: 58,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    child: Row(
                      children: [
                        for (var i = 0; i < 6; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          Expanded(
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: colors[VibicColor.surface],
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: invalid
                                      ? colors[VibicColor.error]
                                      : i == code.text.length
                                      ? colors[VibicColor.accent]
                                      : colors[VibicColor.codeOutline],
                                ),
                              ),
                              child: Text(
                                i < code.text.length ? code.text[i] : '',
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
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Шестизначный код',
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      onChanged: changed,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: Text(
                invalid
                    ? 'Неверный код. Попробуйте 123456.'
                    : 'Тестовый код: 123456',
                style: invalid
                    ? TextStyle(color: colors[VibicColor.error])
                    : hint,
              ),
            ),
            Center(
              child: TextButton(
                onPressed: remaining > 0
                    ? null
                    : () {
                        setState(() {
                          code.clear();
                          invalid = false;
                          startTimer();
                        });
                        focus.requestFocus();
                      },
                child: Text(
                  remaining > 0
                      ? 'Отправить код снова через 00:${remaining.toString().padLeft(2, '0')}'
                      : 'Запросить код снова',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
