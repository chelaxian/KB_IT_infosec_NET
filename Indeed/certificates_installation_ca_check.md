# PAM 3.2: установка падает на «Working with certificates» (CA check: False)

> **Версия:** Indeed PAM 3.2.1, Linux, раздельная установка (`pamcore` + `pamaccess`), собственные сертификаты (`pam.pfx`)

## Симптом

Мастер установки останавливается на шаге **Working with certificates** (Ansible возвращает код 2). В `pam-deploy*.log` видно:

```text
TASK [Show warnings if any]
ok: [localhost] =>
hostvars['localhost'].deploy_warnings:
- Existing certificate status: Not valid
  /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/certs/pamcore.example.com/pam.crt
  Verification results:
    CA check:         False
    Key check:        True
    CN/SAN check:     True
    Expiration check: True
  Manual certificate generation is needed.

TASK [Show fail message]
fatal: [localhost]: FAILED! => changed=false
```

Параметры `Key`, `CN/SAN` и `Expiration` в порядке, не проходит только **CA check**: сертификат сервера не подтверждается CA-файлом `ca.crt`, который передан установщику. Автогенерация при этом отключена (`Automatic certificate generation is disabled`), поэтому установщик не пытается выпустить сертификат сам.

## Структура каталогов установщика

```text
/opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/
├── ca-certificates/
│   └── ca.crt                     ← CA, по которому проверяются сертификаты серверов
├── certs/
│   ├── pamcore.example.com/
│   │   ├── pam.pfx                ← исходный сертификат с ключом
│   │   ├── pam.crt                ← сертификат (извлекается из pfx)
│   │   └── pam.key                ← закрытый ключ (извлекается из pfx)
│   └── pamaccess.example.com/
│       ├── pam.pfx
│       ├── pam.crt
│       └── pam.key
└── selfsigned/                    ← CA, который создаёт сам установщик
```

Состав файлов и этап извлечения зависят от сценария и версии установщика. Сверьте ожидаемые пути в журнале и документации, прежде чем заменять файлы.

## Диагностика

**1. Из pfx извлекаются сертификат и ключ**

```bash
CERT_DIR=/opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/certs/pamaccess.example.com

# Пароль PFX запрашивается интерактивно; ограничьте права до создания ключа
umask 077
openssl pkcs12 -in "$CERT_DIR/pam.pfx" -nokeys -clcerts -out "$CERT_DIR/pam.crt"
openssl pkcs12 -in "$CERT_DIR/pam.pfx" -nocerts -nodes   -out "$CERT_DIR/pam.key"
chmod 600 "$CERT_DIR/pam.key"
```

**2. Кто выпустил сертификат и что лежит в `ca.crt`**

```bash
openssl x509 -in "$CERT_DIR/pam.crt" -noout -subject -issuer -dates
openssl x509 -in /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt -noout -subject
grep -c 'BEGIN CERTIFICATE' /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt
```

Сопоставьте `issuer` сертификата сервера с `subject` промежуточного CA. Совпадение имён само по себе не подтверждает подпись и доверие: проверьте полную цепочку через `openssl verify`. Команда `openssl x509` показывает только первый сертификат PEM-файла, а `grep -c` — число сертификатов.

**3. Проверка цепочки так, как её делает установщик**

```bash
openssl verify \
  -CAfile /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt \
  "$CERT_DIR/pam.crt"
# ожидаемо: .../pam.crt: OK
```

Для отдельной проверки предоставьте корневой CA и промежуточный сертификат явно:

```bash
openssl verify -CAfile root-ca.crt -untrusted intermediate-ca.crt "$CERT_DIR/pam.crt"
```

## Требования к сертификатам PAM 3.5

Для версии 3.5 Indeed указывает действующие серверные сертификаты PFX с одинаковым паролем, отдельный CA в формате PEM `.crt`, RSA-ключ от 2048 бит, EKU `Server Authentication`, Key Usage `Digital Signature` и `Key Encipherment`; подпись SHA-1 не поддерживается. CN и SAN задаются для FQDN в соответствии с ролью узла и схемой балансировки. Для HA проверьте SAN каждого узла и балансировщика, включая общий FQDN PAM там, где он требуется. Подробный перечень зависит от схемы: [требования Indeed PAM 3.5](https://docs.indeed-id.ru/privileged-access-manager/3.5/preparation-for-installation/certificates/).

Проверьте параметры экспортированного серверного сертификата:

```bash
openssl x509 -in "$CERT_DIR/pam.crt" -noout -subject -issuer -dates -ext subjectAltName,extendedKeyUsage
openssl x509 -in "$CERT_DIR/pam.crt" -noout -text | grep -A2 -E 'Key Usage|Public-Key|Signature Algorithm'
```

Синтаксис `-ext` может различаться между версиями OpenSSL; полный вывод доступен через `openssl x509 -in "$CERT_DIR/pam.crt" -noout -text`.

## Решение

Положите в `ca-certificates/ca.crt` **всю цепочку** УЦ, которой подписаны оба сертификата (промежуточный + корневой, в одном файле). Если цепочка есть внутри pfx, её можно извлечь:

```bash
openssl pkcs12 -in "$CERT_DIR/pam.pfx" -nokeys -cacerts \
  -out ca-from-pfx.crt
```

Проверьте содержимое `ca-from-pfx.crt`: PFX может не содержать полной цепочки или доверенного корня. Получите недостающие сертификаты от владельца PKI и сформируйте отдельный файл:

```bash
cat intermediate-ca.crt root-ca.crt > ca-chain.crt
openssl verify -CAfile ca-chain.crt "$CERT_DIR/pam.crt"
```

Повторите `openssl verify` для **каждого** сервера. После проверки сохраните прежний файл CA и передайте проверенную цепочку мастеру согласно процедуре установленной версии. Затем повторите шаг установки и проверьте журнал.

## Если используется самоподписанный CA Indeed

Сверьте сертификаты серверов с цепочкой CA, используемой мастером. Перед перевыпуском сохраните закрытый ключ и цепочку существующего CA и проверьте, какие компоненты ему доверяют. Удаление или замена CA без плана может нарушить доверие уже установленных компонентов. Процедуру автогенерации и замены подбирайте по версии PAM: [автогенерация и замена сертификатов](certificates_wizard_autogen_replace.md).

## Проверка

- Журнал `pam-deploy*.log` не содержит `CA check: False` и `Manual certificate generation is needed`.
- Установка проходит шаг `Working with certificates` и доходит до запуска компонентов.
- После установки открывается консоль управления по `https://<fqdn>/mc`, а `docker ps` показывает все контейнеры `healthy`.

## Источники

- [Indeed PAM 3.2: проблемы с сертификатами](https://docs.indeed-id.ru/privileged-access-manager/3.2/problem-solving/certificate-problems/)
- [Indeed: замена сертификатов и требования к ним](https://support.indeed-id.ru/knowledgebase/article/View/zamena-sertifikatov-v-installyacii-pam)
- [OpenSSL: verify](https://docs.openssl.org/3.0/man1/openssl-verify/)

- [Indeed Education: мастер PAM 3.2 и подготовка цепочки](https://edu.indeed-id.ru/mod/lesson/view.php?id=345)
