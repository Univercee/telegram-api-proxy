#!/bin/sh
# The proxy, end to end, in a stack of its own (docker-compose.test.yml): a server with no
# way out reaches Telegram's API through it, over TLS it does not see into; it opens no
# tunnel without the password, to anywhere else, or for a server it was not told of; and
# it does not start without what it needs.
#
#   sh test.sh        from the root of the repository
#
# Needs Docker, and the internet to build the images. Leaves nothing behind.
set -eu
cd "$(dirname "$0")"
# Git Bash on Windows would rewrite the paths in the commands below.
export MSYS_NO_PATHCONV=1

compose() {
    docker compose -f docker-compose.test.yml "$@"
}
client() {
    compose exec -T client python3 /test/client.py "$@"
}
stranger() {
    compose exec -T stranger python3 /test/client.py "$@"
}
keyclient() {
    compose exec -T keyclient python3 /test/client.py "$@"
}
check() {
    if [ "$2" = "$3" ]; then
        echo "ok    $1"
    else
        echo "FAIL  $1: expected '$3', got '$2'"
        exit 1
    fi
}
stranger_ssh() {
    compose exec -T stranger sh -c "$1"
}
PASSWORD="easymusic:test-password-of-the-proxy"

trap 'compose down --volumes --remove-orphans > /dev/null 2>&1' EXIT
compose down --volumes --remove-orphans > /dev/null 2>&1 || true
compose build --quiet
compose run --rm --no-deps keygen > /dev/null
compose up -d --wait --quiet-pull > /dev/null 2>&1 || {
    compose ps --all
    compose logs --no-color --tail 30
    exit 1
}

# --- what it lets through, and what not
check "without the password, no tunnel" "$(client ask api.telegram.org:443)" "407"
check "nor with another one" "$(client ask api.telegram.org:443 easymusic:a-guess-of-somebody)" "401"
check "with it, a tunnel to Telegram" "$(client ask api.telegram.org:443 "$PASSWORD")" "200"
check "to anywhere else, none" "$(client ask example.com:443 "$PASSWORD")" "403"
check "nor to Telegram on another port" "$(client ask api.telegram.org:80 "$PASSWORD")" "403"
check "a server it was not told of gets none, password or not" \
    "$(stranger ask api.telegram.org:443 "$PASSWORD")" "403"

# --- other hosts, where PROXY_HOSTS says so
hosts() {
    compose exec -T -e ASK_PROXY=hostsproxy client python3 /test/client.py ask "$1" "$PASSWORD"
}
check "by default, Telegram only" "$(client ask graph.example.test:443 "$PASSWORD")" "403"
check "with PROXY_HOSTS, a host it names" "$(hosts graph.example.test:443)" "200"
check "  and Telegram, also named" "$(hosts api.telegram.org:443)" "200"
check "  a subdomain of *.domain" "$(hosts upload.media.example.test:443)" "200"
check "  and a deeper one" "$(hosts a.b.media.example.test:443)" "200"
check "  but not the domain itself" "$(hosts media.example.test:443)" "403"
check "  nor a name that only ends like it" "$(hosts evilmedia.example.test:443)" "403"
check "  nor one that only starts like a named host" "$(hosts graph.example.test.evil.com:443)" "403"
check "  nor another port" "$(hosts graph.example.test:80)" "403"
check "  nor a host it does not name" "$(hosts example.com:443)" "403"

# --- a bot on the blocked server
check "straight, the server cannot reach Telegram, as where it is blocked" \
    "$(compose exec -T -e PROXY_URL= client python3 /test/client.py call getMe | cut -c 1-4)" "FAIL"
check "through the proxy, the bot is answered, over TLS checked end to end" \
    "$(client call getChat)" "true"
check "the proxy logs where it tunnels, never the token" \
    "$(compose logs --no-color proxy | grep -c 'test-token' || true)" "0"
check "  but it does log the tunnel" \
    "$(compose logs --no-color proxy | grep -c 'api.telegram.org' | sed 's/^[1-9][0-9]*$/some/')" "some"

# --- the same, for the holders of a key
SSH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/tmp/known_hosts -p 8888"
check "with the key, the bot is answered through the forwarded port"     "$(keyclient call getChat)" "true"
check "the SSH port of the proxy is not to be reached through the forwarding"     "$(keyclient banner 9999)" "closed"
check "another key is refused"     "$(stranger_ssh 'ssh-keygen -q -t ed25519 -N "" -f /tmp/other && ssh -i /tmp/other '"$SSH_OPTS"' tunnel@keyproxy true 2>&1 | grep -c "Permission denied"')" "1"
check "a password is not asked for"     "$(stranger_ssh 'ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive '"$SSH_OPTS"' tunnel@keyproxy true 2>&1 | grep -c "Permission denied"')" "1"
check "the right key gets no command run"     "$(compose exec -T keyclient sh -c 'ssh -i /keys/id '"$SSH_OPTS"' tunnel@keyproxy echo hello 2>&1 | grep -c "^hello$"' || true)" "0"

# --- what it does not start without
refuses() {
    if said="$(compose run --rm --no-deps "$@" proxy 2>&1)"; then
        echo "FAIL  the proxy started with $*"
        exit 1
    fi
    echo "$said" | grep '^telegram-proxy:' | tail -n 1
}
check "without the servers allowed, it does not start" \
    "$(refuses -e PROXY_ALLOW= | cut -d: -f2)" " PROXY_ALLOW is not set"
check "nor with a password somebody could guess" \
    "$(refuses -e PROXY_PASSWORD=short | cut -c 1-38)" "telegram-proxy: PROXY_PASSWORD must be"
check "with the key but without the keys allowed, it does not start"     "$(refuses -e PROXY_AUTH=key | cut -d: -f2 | cut -c 1-17)" " no public keys"
check "nor with a way to be asked that it does not know"     "$(refuses -e PROXY_AUTH=magic | cut -d: -f2)" " PROXY_AUTH must be password or key"
check "nor with a host that is not one" \
    "$(refuses -e 'PROXY_HOSTS=https://example.com' | cut -c 1-28)" "telegram-proxy: PROXY_HOSTS:"
check "nor with no hosts at all" \
    "$(refuses -e 'PROXY_HOSTS=,' | cut -d: -f2)" " PROXY_HOSTS is empty"
check "nor with an address that is not one" \
    "$(refuses -e PROXY_ALLOW=everyone | cut -c 1-28)" "telegram-proxy: PROXY_ALLOW:"

echo "all proxy checks passed"
