# telegram-proxy

HTTP-прокси к Bot API Telegram для сервера, с которого Telegram недоступен (блокирует
провайдер). Ставится на **другой** сервер, откуда Telegram доступен. Подойдёт любому боту, который умеет
HTTP-прокси.

Внутри — tinyproxy в контейнере. Прокси:

- открывает туннели (`CONNECT`) только к `api.telegram.org:443` — больше никуда. Список
  хостов можно расширить (`PROXY_HOSTS`, раздел «Другие сервисы»);
- пускает либо по паролю и адресу (`PROXY_AUTH=password`, по умолчанию: адреса из
  `PROXY_ALLOW`, пароль `PROXY_USER`/`PROXY_PASSWORD`), либо по ключу (`PROXY_AUTH=key`:
  по SSH, только владельцам приватного ключа);
- токена бота и сообщений не видит: они идут внутри TLS до самого Telegram. Пароль прокси
  передаётся открыто (Basic), но даёт лишь туннель к Telegram и только с разрешённого адреса;
- без адресов или с коротким паролем не запускается; работает без root, файловая система
  только для чтения.

MTProxy не подходит: это прокси для приложений Telegram, а Bot API работает по HTTPS, и ему
нужен обычный HTTP-прокси.

## Установка

Нужен Docker с Compose (на сервере Amnezia Docker уже есть; если `docker compose version` не
находит плагин — `apt install docker-compose-plugin`). Порт — любой свободный (`ss -tlnp`
показывает занятые; Amnezia занимает свои).

```bash
git clone <этот репозиторий> telegram-proxy   # или scp -r с рабочего компьютера
cd telegram-proxy
curl -sS -m 10 -o /dev/null -w '%{http_code}\n' https://api.telegram.org   # 302: отсюда Telegram доступен
cp .env.example .env
chmod 600 .env
sed -i "s/^PROXY_PASSWORD=.*/PROXY_PASSWORD=$(openssl rand -hex 24)/" .env
nano .env                   # PROXY_ALLOW — IP сервера, которому нужен Telegram; PROXY_PORT
docker compose up -d --build
docker compose logs proxy   # telegram-proxy: tunnels to api.telegram.org:443 for <IP>
```

Docker публикует порт в обход ufw: чужие адреса отсекает сам прокси (ответ 403), а без пароля
он не открывает туннель никому. Если у хостинга есть сетевой файрвол, откройте порт только для
обслуживаемого сервера.

Обслуживаемый сервер называет прокси так:

```bash
http://easymusic:<PROXY_PASSWORD>@<адрес этого сервера>:<PROXY_PORT>
```

Проверка с него:

```bash
curl -sS -m 10 -o /dev/null -w '%{http_code}\n' \
  -x "http://easymusic:<PROXY_PASSWORD>@<адрес>:8888" https://api.telegram.org   # 302
```

| Ответ | Причина |
|---|---|
| `407` или `401` | нет пароля или он неверный |
| `403` | адрес сервера не в `PROXY_ALLOW` (он выходит в интернет с другого: `curl -s https://ifconfig.me` на нём), или запрошен хост не из `PROXY_HOSTS` (по умолчанию — только `api.telegram.org`) либо порт не 443 |
| `Connection refused`, `timed out` | прокси не запущен или порт закрыт файрволом хостинга |

Если провайдер блокирует Telegram и через прокси (запрос к прокси идёт открыто, и фильтр
может узнать в нём `api.telegram.org`), нужен шифрованный туннель до этого сервера — например,
XRay и его клиент рядом с ботом, отдающий локальный HTTP-прокси.

## Другие сервисы

Тот же прокси может пускать и к другим API, недоступным с обслуживаемого сервера, — например,
к YouTube, TikTok и Instagram для админки Checkblade. Хосты перечисляются в `.env` через
пробел или запятую. `*.example.com` — любой поддомен `example.com`, но не сам `example.com`.
Порт по-прежнему только 443, остальное закрыто:

```bash
PROXY_HOSTS=api.telegram.org oauth2.googleapis.com www.googleapis.com *.tiktokapis.com api.instagram.com graph.instagram.com
```

Затем `docker compose up -d`. В логе — `telegram-proxy: tunnels to api.telegram.org, oauth2.googleapis.com, …`.
Без `PROXY_HOSTS` прокси, как и раньше, пускает только к Telegram.

## Вход по ключу (SSH)

Вместо пароля и адреса можно пускать по паре ключей. tinyproxy ключей не знает, поэтому при
`PROXY_AUTH=key` он слушает только внутри контейнера, а на порт `PROXY_PORT` встаёт sshd: он
пускает только по публичному ключу (без пароля, без shell и команд) и только пробрасывает
порт к прокси — больше никуда. Заодно весь путь до прокси зашифрован, так что провайдер не
увидит в запросе `api.telegram.org` (см. выше).

На обслуживаемом сервере (тот, которому нужен Telegram) — пара ключей:

```bash
ssh-keygen -t ed25519 -N '' -f ~/.ssh/telegram-proxy   # приватный ключ остаётся здесь
cat ~/.ssh/telegram-proxy.pub                          # эту строку — на сервер прокси
```

На сервере прокси публичные ключи (по строке на ключ) — в файле `authorized_keys` рядом с
`compose.yml`; в `.env` — `PROXY_AUTH=key` и `PROXY_KEYS=./authorized_keys`:

```bash
nano authorized_keys        # вставить строку из telegram-proxy.pub
nano .env                   # PROXY_AUTH=key, PROXY_KEYS=./authorized_keys, PROXY_PORT
docker compose up -d --build
docker compose logs proxy   # telegram-proxy: ssh host key SHA256:...
```

`PROXY_ALLOW` и пароль в этом режиме не нужны. Обслуживаемый сервер держит туннель и называет
прокси локальным адресом:

```bash
ssh -N -i ~/.ssh/telegram-proxy -p <PROXY_PORT> \
  -o ServerAliveInterval=30 -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:8888:127.0.0.1:8889 tunnel@<адрес сервера прокси>
# TG_PROXY_URL=http://127.0.0.1:8888
curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -x http://127.0.0.1:8888 https://api.telegram.org   # 302
```

Пользователь всегда `tunnel`, порт прокси внутри — `8889` (проброс на другой адрес sshd не
даст). Туннель должен жить постоянно: `autossh -M 0` или unit systemd с `Restart=always`
(`ExecStart` — команда `ssh` выше).

Ключ самого сервера прокси создаётся при первом запуске и хранится в томе `hostkeys`, так
что не меняется при пересоздании контейнера. При первом подключении сверьте отпечаток из
`docker compose logs proxy` с тем, что покажет ssh.

| Ответ ssh | Причина |
|---|---|
| `Permission denied (publickey)` | ключа нет в `authorized_keys` или указан не тот (`-i`) |
| `Connection refused`, `timed out` | прокси не запущен или порт закрыт файрволом хостинга |
| `open failed: administratively prohibited` | проброс не на `127.0.0.1:8889` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | том `hostkeys` удалён (ключ сервера новый) — или это не тот сервер |

## Обслуживание

- **Смена пароля:** новый `PROXY_PASSWORD` в `.env` → `docker compose up -d`; затем новый
  адрес прокси на обслуживаемом сервере.
- **Смена ключа:** поправить `authorized_keys` (старую строку убрать) →
  `docker compose restart proxy`.
- **Обновление:** `git pull && docker compose up -d --build` (заодно обновит tinyproxy из
  Alpine).
- **Журнал:** `docker compose logs proxy` — кто и куда открыл туннель; содержимое туннелей в
  него не попадает.

## Тест

```bash
sh test.sh
```

Стенд `docker-compose.test.yml`: сервер без выхода в интернет доходит до поддельного
`api.telegram.org` (TLS с сертификатом тестового центра) только через прокси; прокси не
пускает без пароля, с неверным, с чужого адреса, к другому хосту и порту; в режиме ключа
пускает только владельца ключа (чужой ключ и пароль отвергаются, команды и проброс на другой
порт закрыты); не запускается без настроек. То же делает CI (`.github/workflows/ci.yml`) вместе с shellcheck. Нужен только
Docker; после себя ничего не оставляет.
