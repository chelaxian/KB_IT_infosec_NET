# PamSU на Oracle Linux 7: установка, доверие к сертификатам и ошибки сессии

> **Версия:** Indeed PAM 3.4 · **Ресурс:** Oracle Linux 7.8/7.9, OpenSSL 1.1.1 · **Компонент:** `pamsu` (повышение привилегий без sudo)

PamSU позволяет пользователю, вошедшему на ресурс через PAM, выполнять команды с повышенными правами без членства в `sudoers`: достаточно разрешения в политике PAM. Ниже — последовательность проблем, которые встретились при первом внедрении на Oracle Linux, и их решения.

```mermaid
flowchart LR
    U["Пользователь<br/>pamsu ip a"] --> R["Ресурс (Linux)<br/>pamsu"]
    R -->|"443: аутентификация"| I["pam-idp"]
    R -->|"443: проверка прав"| C["pam-core"]
    I -.-> D[("Каталог")]
```

## 1. Пакет не устанавливается

**Симптом:** установка `pamsu` через `dpkg` не выполняется или пакет не подходит.

На системах семейства RHEL (Oracle Linux, РЕД ОС, CentOS) ставится **rpm**, а не deb. Выбор варианта зависит от совместимости с ОС и библиотеками; документация рекомендует начать с последней OSSL-версии, а при ошибках проверить более ранний вариант:

```bash
cat /etc/os-release
openssl version                 # OpenSSL 1.1.1a  20 Nov 2018
```

Дистрибутив лежит в каталоге `indeed-pam-tools/pamsu/` распакованного архива PAM. Для каждой ОС есть варианты `pamsu-ossl` и `pamsu-no-ossl` под OpenSSL 1.1.1 и 3.x, форматы `.deb` и `.rpm` и контрольные суммы:

```text
indeed-pam.pamsu-ossl(1.1.1s)-v3.4.0-master.<сборка>.x64.rpm
indeed-pam.pamsu-ossl(1.1.1s)-v3.4.0-master.<сборка>.x64.deb
indeed-pam.pamsu-ossl(3.1.8)-v3.4.0-master.<сборка>.x64.rpm
indeed-pam.pamsu-no-ossl(...)-v3.4.0-master.<сборка>.x64.rpm
*.sha512
```

```bash
sha512sum -c "indeed-pam.pamsu-ossl(1.1.1s)-v3.4.0-master.<сборка>.x64.rpm.sha512"
sudo rpm -i "indeed-pam.pamsu-ossl(1.1.1s)-v3.4.0-master.<сборка>.x64.rpm"    # Oracle Linux 7, OpenSSL 1.1.1
```

Пакет под OpenSSL 3.x на Oracle Linux 7 не ставится из-за старой glibc:

```text
ошибка: Неудовлетворенные зависимости:
        libc.so.6(GLIBC_2.18)(64bit) нужен для pamsu-3.4.0.master.<сборка>-1.x86_64
```

В описанном окружении пакет **1.1.1s** установился успешно. На других системах проверяйте зависимости и совместимость отдельно.

После установки задайте адреса компонентов в `/etc/pamsu.conf` (по умолчанию там стоят заглушки):

```text
Set idp_url  https://pam-core.example.com/idp
Set core_url https://pam-core.example.com/core
Set log_path /var/log
Set log_level INFO
```

## 2. «Server unavailable: https://…/idp/»

```text
[ipam_user@srv-1 ~]$ pamsu ip -a
Username: user1
Password for user1:
Server unavailable: https://pam-core.example.com/idp/
```

Проверьте по очереди — от сети к TLS:

```bash
ping pam-core.example.com
nc -zv pam-core.example.com 443
curl https://pam-core.example.com/idp/  -vvv
curl https://pam-core.example.com/core/ -vvv
```

**Сетевой доступ.** PamSU обращается **напрямую** к серверу управления: к IdP — для аутентификации пользователя при выполнении команды, к Core — для проверки права использовать `pamsu`. К серверу доступа (gateway) подключаться не требуется. Поэтому нужно открыть **TCP 443 от ресурса до сервера управления** (в отказоустойчивой схеме — до балансировщиков). Если правила были только в одну сторону (от PAM к ресурсам), PamSU выдаёт «нет связи с Core».

В `/etc/pamsu.conf` проверьте URL Core и IdP по схеме и документации установленной версии.

## 3. Доверие к сертификату на хосте с собственной сборкой OpenSSL

Если порт доступен, но `pamsu` по-прежнему пишет `Server unavailable`, проверьте TLS с самого ресурса:

```bash
openssl s_client -connect pam-core.example.com:443 -servername pam-core.example.com
#   verify error:num=20:unable to get local issuer certificate
#   verify error:num=21:unable to verify the first certificate

openssl s_client -connect pam-core.example.com:443 -servername pam-core.example.com \
  -verify_hostname pam-core.example.com -verify_return_error -CAfile /etc/pki/tls/certs/ca-bundle.crt </dev/null
```

```bash
command -v openssl; openssl version -a | grep -E 'OPENSSLDIR|built'
ls -l /etc/pki/tls/certs/ca-bundle.crt /etc/pki/tls/cert.pem
echo "$SSL_CERT_FILE"
```

В разобранном случае на хосте стоял OpenSSL, **собранный из исходников** (не из репозитория ОС), со своими нестандартными путями в `/usr`, а `pamsu` ориентируется на стандартные пути OpenSSL. Для таких хостов решение состоит из трёх шагов.

**Шаг 1.** Возьмите с сервера управления или доступа цепочку `/etc/indeed/indeed-pam/ca-certificates/ca.crt` и добавьте её в доверенные на целевом сервере:

```bash
sudo install -m 0644 ca-pam.crt /etc/pki/ca-trust/source/anchors/ca-pam.crt
sudo update-ca-trust
sudo update-ca-trust extract

# проверка: сертификат появился в списке якорей доверия
trust list --filter=ca-anchors | grep -i -B2 -A5 'Example-ROOT-CA'
openssl verify -CAfile /etc/pki/tls/certs/ca-bundle.crt <(openssl s_client -connect pam-core.example.com:443 </dev/null 2>/dev/null | openssl x509)
```

**Шаг 2.** Проверьте фактические пути доверия и их тип до изменения ссылок:

```bash
ls -ld /etc/ssl /etc/ssl/certs /etc/ssl/cert.pem /etc/pki/tls/cert.pem
readlink -f /etc/ssl/certs /etc/ssl/cert.pem /etc/pki/tls/cert.pem
openssl version -d
```

В описанном окружении доверенное хранилище Oracle Linux связали с путями, ожидаемыми сборкой OpenSSL. Если перечисленных путей назначения ещё нет, создайте ссылки:

```bash
sudo mkdir -p /etc/ssl
sudo ln -sT /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/cert.pem
sudo ln -sT /etc/pki/tls/certs /etc/ssl/certs
sudo ln -sT /etc/pki/tls/certs/ca-bundle.crt /etc/pki/tls/cert.pem

ls -ld /etc/ssl/cert.pem /etc/ssl/certs /etc/pki/tls/cert.pem
readlink -f /etc/ssl/cert.pem /etc/ssl/certs /etc/pki/tls/cert.pem
```

Команды не перезаписывают существующие файлы и каталоги. Если путь уже существует, сначала выясните, куда он указывает и какими программами используется; замену выполняйте только после проверки зависимостей. Не удаляйте существующий каталог сертификатов ради создания ссылки.

В описанном окружении нестандартные пути OpenSSL потребовали настройки системных ссылок. Состав и расположение хранилища зависят от ОС и пакета: проверьте ссылки и зависимости с администратором ОС до изменения. Команда `ln -sf` с существующим каталогом назначения может создать ссылку **внутри** каталога, а не заменить его.

**Шаг 3.** Установите пакет `pamsu` (раздел 1) и проверьте:

```bash
pamsu ip a
```

Для однотипных серверов процедуру тиражируют скриптом (ssh/ansible с jump-хоста или с серверов PAM). Сначала отработайте её на одном сервере.

## 4. «It is not a PAM-controlled session»

```text
[ipam_user@srv-2 ~]$ pamsu ip a
Username: user1
Password for user1:
OTP: ******
It is not a PAM-controlled session. Open the session via PAM to run pamsu command.
```

`pamsu` определяет пользователя и сессию по переменным `LC_PAM_USER` и `LC_PAM_SESSION_ID`, которые SSH Proxy передаёт на ресурс. Их должен принять `sshd`:

```bash
sudo grep -n 'AcceptEnv' /etc/ssh/sshd_config
```

```diff
-#AcceptEnv LC_*
+AcceptEnv LC_PAM_USER LC_PAM_SESSION_ID
```

Допустима и маска `AcceptEnv LC_*`. После правки:

```bash
sudo sshd -t && sudo systemctl restart sshd
```

Если проверка «не помогла» — убедитесь, что сессия открыта **через PAM** (команда `ssh "...@<сервер_доступа>" -p 2222` или ссылка из пользовательской консоли), а не прямым входом на ресурс: в прямой сессии переменных нет. И не забудьте перезапустить `sshd` — в разобранном случае именно этого шага не хватало.

## 5. «PAM не может верифицировать использование pamsu на этом ресурсе»

Сообщение означает, что для пары «ресурс + учётная запись» PAM не нашёл разрешения. Проверьте:

- Сверьте имя ресурса в PAM с `hostname` и `hostname -f` на Linux-хосте; правила сопоставления зависят от способа добавления ресурса и версии. В одном окружении требовалось короткое имя хоста.
- В политике разрешён запуск `pamsu` для этой УЗ и ресурса.
- Пользователь запускает команду из PAM-сессии под нужной УЗ (`ipam_user`).

## Проверка

```bash
pamsu id          # uid=0(root) после аутентификации и OTP
```

В аудите PAM появляется событие выполнения команды через `pamsu`.

## Источники

- [Indeed PAM 3.4: установка и настройка PamSU](https://docs.indeed-id.ru/privileged-access-manager/3.4/setup/additional-components/pamsu/)
- [OpenSSL s_client](https://docs.openssl.org/3.0/man1/openssl-s_client/)
