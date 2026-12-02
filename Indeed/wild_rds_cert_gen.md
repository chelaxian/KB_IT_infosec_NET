# Тестовый выпуск сертификата RDS

Пример создаёт собственный удостоверяющий центр и предназначен для изолированного стенда. Для рабочей среды используйте утверждённую инфраструктуру удостоверяющего центра и требования вашей версии PAM. Сертификаты такого центра будут доверенными только после его безопасного распространения; закрытый ключ CA необходимо защищать отдельно. Значения DNS ниже — условные примеры.

## Что получится

| Файл | Назначение |
| --- | --- |
| `ca.crt` | сертификат тестового CA для настройки доверия |
| `ca.key` | закрытый ключ CA для выпуска сертификатов |
| `rds.crt` и `rds.key` | сертификат сервера и его закрытый ключ |
| `rds.example.test.pfx` | сертификат сервера, ключ и сертификат CA для импорта |

Укажите DNS-имя сервера в `CN` и разделе `alt_names`; имя, используемое клиентом, должно совпадать с SAN. Сценарий выводит путь к отдельному рабочему каталогу. Пароль PFX запрашивается интерактивно.

## Создание сертификата

```bash
#!/bin/bash
# Генерация тестового CA, сертификата сервера RDS и PFX

set -euo pipefail

CN="rds.example.test"
umask 077
read -r -s -p 'Пароль PFX: ' PAM_PFX_PASSWORD
printf '\n'
export PAM_PFX_PASSWORD
WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/pam-rds-cert.XXXXXXXX")"
DAYS_CA=3650
DAYS_SRV=825   # можно 3650, но 825 чаще “без сюрпризов” в Windows политиках

mkdir -p "$WORKDIR"
cd "$WORKDIR"

# 1) Root CA (с правильными CA extensions)
cat > ca.conf <<'EOF'
[ req ]
prompt = no
distinguished_name = dn
x509_extensions = v3_ca

[ dn ]
C=RU
ST=Moscow
L=Moscow
O=Example
OU=IT
CN=IndeedPAM CA

[ v3_ca ]
basicConstraints = critical, CA:TRUE
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
EOF

openssl genrsa -out ca.key 4096
openssl req -new -x509 -key ca.key -out ca.crt -days "$DAYS_CA" -sha256 -config ca.conf

# 2) Server key
openssl genrsa -out rds.key 2048

# 3) CSR + server cert extensions (SAN + EKU под RDS)
cat > san.conf <<EOF
[ req ]
prompt = no
distinguished_name = dn
req_extensions = v3_req

[ dn ]
C=RU
ST=Moscow
L=Moscow
O=Example
OU=IT
CN=${CN}

[ v3_req ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature, keyEncipherment

# EKU: обычный serverAuth + Remote Desktop Authentication (OID)
extendedKeyUsage = serverAuth, 1.3.6.1.4.1.311.54.1.2

subjectAltName = @alt_names

[ alt_names ]
DNS.1 = ${CN}
DNS.2 = *.example.test
DNS.3 = example.test
EOF

openssl req -new -key rds.key -out rds.csr -sha256 -config san.conf

# Важно: копируем extensions из san.conf при подписи
openssl x509 -req \
  -in rds.csr \
  -CA ca.crt -CAkey ca.key -CAcreateserial \
  -out rds.crt \
  -days "$DAYS_SRV" -sha256 \
  -extensions v3_req -extfile san.conf

# 4) PFX (включаем цепочку до CA)
openssl pkcs12 -export \
  -in rds.crt -inkey rds.key \
  -certfile ca.crt \
  -name "${CN}" \
  -out "${CN}.pfx" \
  -passout env:PAM_PFX_PASSWORD

# 5) Проверки
echo "=== SERVER CERT (SAN/EKU) ==="
openssl x509 -in rds.crt -text -noout | grep -A12 -E "Subject:|Issuer:|X509v3 Subject Alternative Name|X509v3 Extended Key Usage|X509v3 Key Usage|Basic Constraints"

echo "=== PFX CONTENTS ==="
openssl pkcs12 -in "${CN}.pfx" -info -noout -passin env:PAM_PFX_PASSWORD
unset PAM_PFX_PASSWORD

echo "=== FILES ==="
printf 'Каталог результата: %s\n' "$WORKDIR"
ls -la

```

## Проверка готового сертификата

```bash
openssl verify -CAfile ca.crt -verify_hostname rds.example.test rds.crt
openssl x509 -in rds.crt -noout -dates -ext subjectAltName,extendedKeyUsage
```

Проверяйте файл в каталоге, который выводит сценарий, и импортируйте PFX на сервер RDS с закрытым ключом.
