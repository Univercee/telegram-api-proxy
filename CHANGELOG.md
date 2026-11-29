# История изменений

Формат — [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/), версии — по
[Semantic Versioning](https://semver.org/lang/ru/).

## [Не выпущено]

### Добавлено

- `PROXY_HOSTS`: к каким ещё хостам (порт 443) прокси открывает туннели; `*.domain` —
  любой поддомен. По умолчанию — только `api.telegram.org`, как раньше. Нужен, например,
  админке Checkblade для YouTube, TikTok и Instagram.
- HTTP-прокси к Bot API Telegram на tinyproxy: туннели только к `api.telegram.org:443`,
  только для адресов `PROXY_ALLOW`, только с паролем; без настроек не запускается.
  Вынесен из репозитория EasyMusic (`infra/telegram-proxy/`).
- Вход по ключу: `PROXY_AUTH=key` ставит перед tinyproxy sshd, который пускает только по
  публичным ключам из `PROXY_KEYS` и только пробрасывает порт к прокси (без пароля, shell
  и команд); путь до прокси шифруется. Ключ сервера хранится в томе `hostkeys`.
- Сквозной тест `test.sh` и CI.
