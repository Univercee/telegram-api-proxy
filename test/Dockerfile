# The tools of the test of the proxy (test.sh): Telegram's API as far as it needs it, and
# the servers that ask through the proxy.
FROM python:3.13-alpine
RUN apk add --no-cache openssl openssh-client
COPY telegram.py client.py /test/
