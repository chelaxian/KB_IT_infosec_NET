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

Для каждого сервера нужны **все три** файла. Если в каталоге хоста лежит только `pam.pfx`, установщик сообщает, что `pam.crt` и `pam.key` не найдены. Если каталога хоста нет вовсе, он создаётся пустым и установщик пытается сгенерировать самоподписанный сертификат.

## Диагностика

**1. Из pfx извлекаются сертификат и ключ**

```bash
CERT_DIR=/opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/certs/pamaccess.example.com

# пароль pfx вводится интерактивно (-passin stdin), чтобы он не попал в историю команд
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

`issuer` сертификата сервера должен совпадать с `subject` одного из сертификатов в `ca.crt`. Если нет (например, сертификат выпущен публичным промежуточным УЦ, а в `ca.crt` лежит другой УЦ) — это и есть `CA check: False`.

**3. Проверка цепочки так, как её делает установщик**

```bash
openssl verify \
  -CAfile /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt \
  "$CERT_DIR/pam.crt"
# ожидаемо: .../pam.crt: OK
```

Если промежуточный УЦ не входит в `ca.crt`, укажите его как `-untrusted <intermediate>.crt` — так проверка покажет, чего не хватает.

## Решение

Положите в `ca-certificates/ca.crt` **всю цепочку** УЦ, которой подписаны оба сертификата (промежуточный + корневой, в одном файле). Если цепочка есть внутри pfx, её можно извлечь:

```bash
openssl pkcs12 -in "$CERT_DIR/pam.pfx" -nokeys -cacerts \
  -out /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt
```

Если в pfx только конечный сертификат (команда не вывела сертификатов), скачайте промежуточный и корневой УЦ у издателя и объедините:

```bash
cat intermediate-ca.crt root-ca.crt > /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target/ca-certificates/ca.crt
```

Повторите `openssl verify` для **каждого** сервера. Когда оба проверяются как `OK`, запустите установку заново: шаг сертификатов проходит и установка переходит к следующим этапам.

## Если используется самоподписанный CA Indeed

Сертификаты обоих серверов должны быть выпущены одним CA из `workdir/target/selfsigned/`. После переименования хостов или ручной смены CA в каталогах остаются старые файлы. Удалите их и разрешите установщику создать всё заново (включите автогенерацию в `vars.yml`):

```bash
cd /opt/IndeedPAM_3.2.1_RU/indeed-pam/workdir/target
cp -a certs /root/pam-certs-backup
rm -f certs/*/pam.pfx selfsigned/ca.*
```

```diff
selfsigned:
-  auto_gen: false
+  auto_gen: true
```

> Перед удалением сохраните `certs/` и `selfsigned/`: закрытый ключ CA невозможно восстановить.

## Проверка

- Журнал `pam-deploy*.log` не содержит `CA check: False` и `Manual certificate generation is needed`.
- Установка проходит шаг `Working with certificates` и доходит до запуска компонентов.
- После установки открывается консоль управления по `https://<fqdn>/mc`, а `docker ps` показывает все контейнеры `healthy`.

## Источники

- [Indeed PAM 3.2: проблемы с сертификатами](https://docs.indeed-id.ru/privileged-access-manager/3.2/problem-solving/certificate-problems/)
- [Indeed: замена сертификатов и требования к ним](https://support.indeed-id.ru/knowledgebase/article/View/zamena-sertifikatov-v-installyacii-pam)
- [OpenSSL: verify](https://docs.openssl.org/3.0/man1/openssl-verify/)
