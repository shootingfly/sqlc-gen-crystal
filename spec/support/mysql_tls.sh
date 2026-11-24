#!/bin/sh
# Create disposable test credentials, never production certificates.
set -eu
output=$1
mkdir -p "$output"
chmod 755 "$output"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$output/ca.key" -out "$output/ca.pem" -days 2 -subj /CN=crsql-test-ca
openssl req -newkey rsa:2048 -nodes -keyout "$output/server.key" -out "$output/server.csr" -subj /CN=localhost
printf 'subjectAltName=DNS:localhost\nextendedKeyUsage=serverAuth\n' > "$output/server.ext"
openssl x509 -req -in "$output/server.csr" -CA "$output/ca.pem" -CAkey "$output/ca.key" -CAcreateserial -out "$output/server.pem" -days 2 -extfile "$output/server.ext"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$output/other-ca.key" -out "$output/other-ca.pem" -days 2 -subj /CN=crsql-untrusted-ca
# The disposable server key must be readable by the database container's user.
chmod 644 "$output/server.key"
