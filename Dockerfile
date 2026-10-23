# An HTTP proxy to Telegram's Bot API, for a server that cannot reach Telegram (README.md).
# It runs on another server, one that can, and tunnels to api.telegram.org:443 only: for
# the addresses it is told, with a password, or for the holders of a key, over SSH. Built
# where it runs: `docker compose up -d --build` (compose.yml).
FROM alpine:3.22

RUN apk add --no-cache tinyproxy openssh-server openssh-keygen \
    && adduser -D -s /sbin/nologin tunnel \
    # sshd turns away a user whose password is locked, as adduser leaves it.
    && echo "tunnel:$(head -c 32 /dev/urandom | base64)" | chpasswd \
    && mkdir /hostkeys \
    && chown tunnel /hostkeys

COPY entrypoint.sh /usr/local/lib/telegram-proxy/entrypoint.sh

# Nothing of it needs root: the configuration is written to /tmp, the port is above 1024,
# and the key of the SSH server is kept in /hostkeys.
USER tunnel
EXPOSE 8888
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s \
    # With a key, 8888 is sshd's, which would count each check as a failed login; the one
    # to ask is the proxy behind it (and entrypoint.sh ends if sshd does).
    CMD nc -z 127.0.0.1 8889 || nc -z 127.0.0.1 8888 || exit 1
ENTRYPOINT ["/bin/sh", "/usr/local/lib/telegram-proxy/entrypoint.sh"]
