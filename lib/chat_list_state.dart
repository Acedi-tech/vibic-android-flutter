import 'package:material_ui/material_ui.dart';

import 'theme.dart';

// Figma 461:6. Both platforms share the list content inside the platform shell.
enum ChatNotice {
  empty(
    'Чатов пока нет',
    'Найдите человека по номеру телефона или имени пользователя.',
  ),
  error('Не удалось загрузить чаты', 'Попробуйте ещё раз через минуту.'),
  offline(
    'Нет подключения',
    'Проверьте Wi-Fi или мобильную сеть и попробуйте снова.',
  );

  const ChatNotice(this.title, this.description);
  final String title;
  final String description;
}

class ChatListNotice extends StatelessWidget {
  const ChatListNotice({
    super.key,
    required this.kind,
    required this.onAction,
    required this.onRefresh,
  });

  final ChatNotice kind;
  final VoidCallback onAction;
  final RefreshCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final colors = VibicPalette.of(context);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              // Figma 461:6 centers the iOS notice 12.5 pt above mid-screen.
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                Theme.of(context).platform == TargetPlatform.iOS ? 185 : 145,
              ),
              child: Center(
                child: SizedBox(
                  width: 340,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        liveRegion: true,
                        header: true,
                        child: Text(
                          kind.title,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            height: 22 / 18,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0,
                            color: colors[VibicColor.stateTitle],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: 278,
                        child: Text(
                          kind.description,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            letterSpacing: 0,
                            color: colors[VibicColor.stateDescription],
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: 194,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: colors[VibicColor.stateAction],
                            foregroundColor: colors[VibicColor.onStateAction],
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                            minimumSize: const Size(0, 51),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 15,
                            ),
                          ),
                          onPressed: onAction,
                          child: Text(
                            kind == ChatNotice.empty
                                ? 'Начать чат'
                                : 'Повторить',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              height: 21 / 17,
                              letterSpacing: 0,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChatListSkeleton extends StatelessWidget {
  const ChatListSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final color = VibicPalette.of(context)[VibicColor.skeleton];
    Widget bar(double height, [double? width]) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
    return Semantics(
      label: 'Загрузка чатов',
      liveRegion: true,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 145),
        itemCount: 6,
        separatorBuilder: (_, _) => const SizedBox(height: 25),
        itemBuilder: (_, _) => Row(
          children: [
            bar(48, 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [bar(14, 138), const SizedBox(height: 10), bar(12)],
              ),
            ),
            const SizedBox(width: 14),
            bar(10, 40),
          ],
        ),
      ),
    );
  }
}
