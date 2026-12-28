# Посредник пушей

Плагин `push-notifications` в bb отправляет уведомления только через Expo, а этому приложению нужен прямой доступ к Apple (APNs). Посредник принимает запросы плагина и отправляет пуши приложения в APNs вашим ключом. Пуши других приложений он без изменений передаёт в Expo.

Когда и о чём уведомлять, решает плагин.

## Что понадобится

- Платная подписка Apple Developer: без неё нет ключа APNs.
- Node.js 22 на той же машине, где работает bb.
- Приложение, собранное с вашим `BB_BUNDLE_ID`.

## Установка

1. Создайте ключ APNs в [Apple Developer](https://developer.apple.com/account/resources/authkeys/list) и скачайте файл `.p8`.
2. Положите ключ и настройки в `~/.config/bb-push`:

   ```bash
   mkdir -p ~/.config/bb-push
   cp config.example.json ~/.config/bb-push/config.json
   cp ~/Downloads/AuthKey_ABC123DEFG.p8 ~/.config/bb-push/apns.p8
   chmod 600 ~/.config/bb-push/*
   ```

3. Впишите в `config.json` свои `keyId`, `teamId` и `bundleIds`.
4. Запустите посредник:

   ```bash
   node relay.mjs
   ```

5. Направьте на него плагин:

   ```bash
   bb plugin config push-notifications set expoPushUrl http://127.0.0.1:38920/send
   ```

6. Откройте приложение и разрешите уведомления. В `bb push-notifications list` появится ваш iPhone.

Другую папку с настройками можно задать переменной `BB_PUSH_CONFIG`. Прокси посредник берёт из `HTTPS_PROXY`.

## Автозапуск в Linux

```bash
mkdir -p ~/opt/bb-push-relay ~/.config/systemd/user
cp relay.mjs ~/opt/bb-push-relay/
cp bb-push-relay.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now bb-push-relay
```

Логи: `journalctl --user -u bb-push-relay`.

## Вернуть Expo

```bash
bb plugin config push-notifications unset expoPushUrl
```

## Тесты

```bash
node --test
```
