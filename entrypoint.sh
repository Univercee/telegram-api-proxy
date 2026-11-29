#!/bin/sh
# The proxy to Telegram (Dockerfile): tinyproxy, configured from the environment at
# each start, and refusing to start with anything missing. Who may use it is PROXY_AUTH:
#
#   password (default)  the addresses it serves, and a password
#     PROXY_ALLOW     the addresses it serves (the blocked server's), IPs or CIDRs,
#                     separated by spaces or commas; everybody else is refused
#     PROXY_USER      the name and password asked of them (Basic): that server names the
#     PROXY_PASSWORD  proxy as http://PROXY_USER:PROXY_PASSWORD@host:port
#
#   key                 a key pair, over SSH
#     tinyproxy listens on the loopback of the container only, and sshd takes the port
#     in its place: the blocked server holds the private key and forwards a local port
#     to the proxy (ssh -L), the public keys are the lines of /etc/telegram-proxy/
#     authorized_keys. sshd lets nothing else through: no shell, no password, no other
#     destination than the proxy.
#
# It opens tunnels (CONNECT) to port 443 of the hosts in PROXY_HOSTS (api.telegram.org
# unless said) and nothing else: what goes through them stays inside TLS to the service,
# the proxy never sees a token.
#
#   PROXY_HOSTS     host names, separated by spaces or commas; *.example.com stands for
#                   every subdomain of example.com (not example.com itself)
set -eu

die() {
    echo "telegram-proxy: $*" >&2
    exit 1
}

PROXY_AUTH="${PROXY_AUTH:-password}"
KEYS=/etc/telegram-proxy/authorized_keys
HOST_KEY=/hostkeys/ssh_host_ed25519_key

case "$PROXY_AUTH" in
password)
    [ -n "${PROXY_ALLOW:-}" ] || die "PROXY_ALLOW is not set: which server may use the proxy (its IP address)?"
    [ -n "${PROXY_USER:-}" ] || die "PROXY_USER is not set"
    # It goes into a URL as it is: letters, digits and - . _ ~ only, and long enough that
    # nobody guesses it.
    printf '%s' "$PROXY_USER" | grep -Eq '^[A-Za-z0-9._~-]+$' ||
        die "PROXY_USER may hold letters, digits and - . _ ~ only"
    printf '%s' "${PROXY_PASSWORD:-}" | grep -Eq '^[A-Za-z0-9._~-]{20,}$' ||
        die "PROXY_PASSWORD must be 20 or more letters, digits and - . _ ~ (openssl rand -hex 24)"

    access=""
    for address in $(echo "$PROXY_ALLOW" | tr ',' ' '); do
        printf '%s' "$address" | grep -Eq '^[0-9a-fA-F.:]+(/[0-9]+)?$' ||
            die "PROXY_ALLOW: '$address' is not an IP address or a CIDR"
        access="${access}Allow $address
"
    done
    access="${access}BasicAuth $PROXY_USER $PROXY_PASSWORD
"
    port=8888
    listen=0.0.0.0
    ;;
key)
    # Not a directory: that is what Docker makes of a file that is not there.
    [ -f "$KEYS" ] || die "no public keys: PROXY_KEYS must name a file of them (authorized_keys)"
    ssh-keygen -lf "$KEYS" > /dev/null 2>&1 ||
        die "$KEYS holds no public key, or one that is not (one per line, as ssh-keygen -y prints it)"
    access="Allow 127.0.0.1
"
    # sshd is the one at the port that is published.
    port=8889
    listen=127.0.0.1
    ;;
*)
    die "PROXY_AUTH must be password or key"
    ;;
esac

# The hosts it tunnels to, as anchored patterns: nothing else matches.
PROXY_HOSTS="${PROXY_HOSTS:-api.telegram.org}"
: > /tmp/filter
hosts=""
# *.domain is a word, not a file pattern
set -f
for host in $(echo "$PROXY_HOSTS" | tr ',' ' '); do
    printf '%s' "$host" | grep -Eq '^(\*\.)?([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$' ||
        die "PROXY_HOSTS: '$host' is not a host name (or *.domain), in lower case"
    domain="$(printf '%s' "${host#\*.}" | sed 's/\./\\./g')"
    case "$host" in
    '*.'*) printf '^([a-z0-9-]+\\.)+%s$\n' "$domain" >> /tmp/filter ;;
    *) printf '^%s$\n' "$domain" >> /tmp/filter ;;
    esac
    hosts="${hosts:+$hosts, }$host"
done
set +f
[ -n "$hosts" ] || die "PROXY_HOSTS is empty: which hosts may it tunnel to?"

cat > /tmp/tinyproxy.conf << EOF
Port $port
Listen $listen
Timeout 60
MaxClients 50
# Each tunnel is said in the log: who, and to where. Not what goes through it.
LogLevel Connect
${access}ConnectPort 443
Filter "/tmp/filter"
FilterType ere
FilterDefaultDeny Yes
DisableViaHeader Yes
EOF

if [ "$PROXY_AUTH" = password ]; then
    echo "telegram-proxy: tunnels to $hosts (port 443) for $(echo "$PROXY_ALLOW" | tr ',' ' ')"
    exec tinyproxy -d -c /tmp/tinyproxy.conf
fi

# The key of the server is made once and kept (/hostkeys), so that the clients can know it.
[ -f "$HOST_KEY" ] || ssh-keygen -q -t ed25519 -N '' -C telegram-proxy -f "$HOST_KEY"

cat > /tmp/sshd_config << EOF
Port 8888
ListenAddress 0.0.0.0
HostKey $HOST_KEY
PidFile none
LogLevel VERBOSE
LoginGraceTime 20
MaxAuthTries 3
MaxStartups 10:30:30
# Public keys only, the ones listed, for the one user.
AllowUsers tunnel
AuthenticationMethods publickey
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
AuthorizedKeysFile $KEYS
# The file is a read-only mount of somebody else's.
StrictModes no
# A port forwarded to the proxy, and nothing else: no shell, no commands.
AllowTcpForwarding local
PermitOpen 127.0.0.1:$port
GatewayPorts no
PermitTTY no
PermitTunnel no
PermitUserEnvironment no
AllowAgentForwarding no
X11Forwarding no
ForceCommand /bin/false
EOF

echo "telegram-proxy: tunnels to $hosts (port 443) for the holders of the keys in $KEYS"
echo "telegram-proxy: ssh host key $(ssh-keygen -lf "$HOST_KEY.pub" | cut -d' ' -f2)"

# Two processes: if either goes, the container goes, and is started again.
tinyproxy -d -c /tmp/tinyproxy.conf &
proxy=$!
/usr/sbin/sshd -D -e -f /tmp/sshd_config &
sshd=$!
trap 'kill "$proxy" "$sshd" 2> /dev/null; exit 0' TERM INT
while kill -0 "$proxy" 2> /dev/null && kill -0 "$sshd" 2> /dev/null; do
    sleep 1
done
kill "$proxy" "$sshd" 2> /dev/null || true
exit 1
