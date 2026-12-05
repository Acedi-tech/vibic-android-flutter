# Vibic для Android и iOS · Flutter

Первый этап переноса мобильных экранов из ветки `dark-theme`. В приложении доступны список чатов, поиск, фильтры «Все», «Личные» и «Сообщества» и экран переписки. Чтобы переслать сообщение, удерживайте его, нажмите «Переслать» и выберите чат. Получателя можно найти по названию. Пробные сообщения появляются в истории и обновляют строку чата до перезапуска приложения.

[Макеты Figma](https://www.figma.com/design/uD312M8lJDp2csaNe4U1aU/vibic?node-id=276-3)

## Вход в тестовую сборку

Введите десять цифр номера после +7 и демокод 123456. Проверка выполняется локально, SMS не отправляется. После перезапуска приложения вход можно пройти заново.

## Запуск на Android

Понадобятся Flutter 3.50+, JDK 17 и Android SDK. Откройте этот репозиторий как Flutter-проект в Android Studio. Запустите Android-эмулятор или подключите телефон с включённой отладкой по USB.

```sh
flutter pub get
flutter devices
flutter run -d <device-id>
```

Для новых сборок Android по умолчанию сразу запускайте `flutter build apk --release`. Собирайте `debug` только по отдельному запросу. Для установки и распространения релизного APK нужна настроенная релизная подпись Android.

На Android приложение отображается как **Vibic** и использует идентификатор `com.vibic.vibic_flutter_preview`.

## Запуск на iPhone

На Mac с Xcode выполните `flutter pub get` в корне репозитория. Запустите симулятор iPhone, найдите его через `flutter devices` и выполните `flutter run -d <device-id>`. Для установки на физический iPhone откройте `ios/Runner.xcworkspace` и выберите свою команду в Signing & Capabilities цели Runner.

## Код

- `lib/main.dart` запускает Flutter-приложение.
- `lib/chats.dart` содержит список чатов и фильтры.
- `lib/conversation.dart` содержит переписку и поле ввода.
- `android/` содержит Gradle-конфигурацию и точку входа Android.

Для ревью используются локальные примеры. Авторизация, соединение с сервером, вложения и аудио потребуют отдельного этапа. В исходном [Android-проекте на Kotlin](https://github.com/archinka207/vibic-android) за список и переписку отвечают `MainFragment` и `ChatDetailActivity`.

```sh
flutter analyze
flutter test
```

## Планы

- [Добавить светлую тему](https://github.com/Acedi-tech/vibic-android-flutter/issues/1)

Цвета экранов и SVG-иконок берутся из `VibicPalette` в `lib/theme.dart`. Чтобы
подключить светлую тему, задайте цвета для `VibicColor`, соберите её через
`vibicTheme` с `Brightness.light` и передайте в `MaterialApp.lightTheme`.
Сейчас приложение запускается с тёмной палитрой.
