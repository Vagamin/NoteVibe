# NoteVibe

Блокнот для Windows и Android. Заметки синхронизируются напрямую между вашими
устройствами по домашней Wi-Fi сети. Облака и регистрации нет, передача шифруется.

[![Скачать для Windows](https://img.shields.io/badge/%D0%A1%D0%BA%D0%B0%D1%87%D0%B0%D1%82%D1%8C%20%D0%B4%D0%BB%D1%8F%20Windows-0078D4?style=for-the-badge)](https://github.com/Vagamin/NoteVibe/releases/latest/download/NoteVibe.exe)
[![Скачать для Android](https://img.shields.io/badge/%D0%A1%D0%BA%D0%B0%D1%87%D0%B0%D1%82%D1%8C%20%D0%B4%D0%BB%D1%8F%20Android-267A43?style=for-the-badge)](https://github.com/Vagamin/NoteVibe/releases/latest/download/NoteVibe-Android-arm64-v8a.apk)

**Windows:** скачайте и запустите EXE, установка не нужна.

**Android:** скачайте и откройте APK. Он подходит большинству современных телефонов.

[Другие варианты загрузки](#установка) · [Последний релиз](https://github.com/Vagamin/NoteVibe/releases/latest)

## Что нового в 1.7.17

- **Windows:** при наведении на чекбокс в редакторе курсор меняется на «руку».
- **Карточки заметок:** при перерисовке больше не нужно заново запрашивать число вложений из базы. Счётчик по-прежнему обновляется при добавлении и удалении файлов.

<p align="center">
  <img src="docs/screenshots/pc-main.png" alt="NoteVibe на ПК" height="320">
  <img src="docs/screenshots/1.jpg" alt="NoteVibe на Android" height="320">
</p>

## Что умеет

- **Заметки:** форматирование, чек-листы, поиск, папки, важные заметки сверху и архив.
- **Вложения:** фото и файлы до 100 МБ, миниатюры и собственные названия.
- **Синхронизация:** устройства находят друг друга в сети, пара подключается по QR-коду.
- **Безопасность:** шифрование передачи, ключи хранятся в защищённом хранилище системы.
- **Интерфейс:** светлая, тёмная и системная темы; на ПК — две панели и действия с заметками по правому клику.
- **Разовая передача:** выбранные заметки по QR без постоянного сопряжения, с прогрессом и подтверждением.
- **Шифрование Windows:** дополнительный пароль для базы, вложений и ключей синхронизации.
- **Напоминания Android:** однократное уведомление прочитать заметку.

## Установка

Для первой установки воспользуйтесь кнопками вверху страницы. Если нужен другой вариант:

| Устройство | Файл |
|---|---|
| Windows (для ручной распаковки) | [Скачать ZIP](https://github.com/Vagamin/NoteVibe/releases/latest/download/NoteVibe-Windows-Portable.zip) |
| Android (старый 32-битный телефон) | [Скачать APK для ARM 32-bit](https://github.com/Vagamin/NoteVibe/releases/latest/download/NoteVibe-Android-armeabi-v7a.apk) |
| Android (эмулятор x86_64) | [Скачать APK для x86_64](https://github.com/Vagamin/NoteVibe/releases/latest/download/NoteVibe-Android-x86_64.apk) |

[Все версии](https://github.com/Vagamin/NoteVibe/releases)

Устанавливайте обновление поверх прежней версии: Android-пакет, подпись
и папка `NoteVibe-Data` сохранены для совместимости.

## Первое подключение

1. Запустите приложение на ПК и на телефоне в одной Wi-Fi сети.
2. На ПК: **Устройства → Показать код**.
3. На телефоне: **Устройства → Сканировать** и наведите камеру на QR-код.
   Без камеры введите 6-значный код.

## Документация

* [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): устройство приложения
* [docs/PROTOCOL.md](docs/PROTOCOL.md): сеть, сопряжение, шифрование
* [docs/BUILD.md](docs/BUILD.md): сборка, запуск, устранение неполадок
* [RELEASE.md](RELEASE.md): порядок выпуска

## Версии

Номер версии `MAJOR.MINOR.PATCH`: новая функция увеличивает `MINOR`,
исправление `PATCH`, глобальное изменение `MAJOR`.
