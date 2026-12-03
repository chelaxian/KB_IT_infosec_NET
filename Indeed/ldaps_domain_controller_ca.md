# LDAPS не работает, а LDAP работает: нет доверия к сертификату контроллера домена

> **Версия:** Indeed PAM 3.x, Linux (сервер управления) · **Компоненты:** `pam-core`, `pam-idp`

## Симптом

После переключения подключения к каталогу с LDAP (389) на LDAPS (636) вход пользователей и синхронизация не работают. В журналах PAM по ключевым словам ничего внятного нет, а коллеги утверждают, что LDAPS в домене «работает». Проверки с сервера управления:

```bash
curl -v ldaps://example.local:636 \
  --cacert /etc/indeed/indeed-pam/ca-certificates/ca.crt \
  -u 'app_ldap_pam@example.local'
```

```text
* Connected to example.local (192.0.2.10) port 636
* TLSv1.2 (IN), TLS handshake, Certificate (11):
* TLSv1.2 (OUT), TLS alert, unknown CA (560):
* SSL certificate problem: unable to get local issuer certificate
curl: (60) SSL certificate problem: unable to get local issuer certificate
```

```bash
env LDAPTLS_CACERT=/etc/indeed/indeed-pam/ca-certificates/ca.crt \
  ldapsearch -x -LLL -H ldaps://example.local:636 \
  -D 'CN=app_ldap_pam,OU=Service,DC=example,DC=local' -W -b 'DC=example,DC=local'
```

```text
ldap_sasl_bind(SIMPLE): Can't contact LDAP server (-1)
```

## Причина

Контроллеры домена отдают LDAPS-сертификат, выпущенный внутренним УЦ предприятия, а в `ca.crt` PAM лежит другой сертификат (или только часть цепочки). Из-за этого `openssl` не может построить цепочку:

```bash
openssl s_client -connect example.local:636 \
  -CAfile /etc/indeed/indeed-pam/ca-certificates/ca.crt -showcerts </dev/null
```

```text
depth=0 CN=dc1.example.local
verify error:num=20:unable to get local issuer certificate
verify error:num=21:unable to verify the first certificate
---
Certificate chain
 0 s:CN=dc1.example.local
   i:CN=example-DC2-CA                 ← издатель сертификата DC
```

Сравните `issuer` сертификата контроллера и `subject` сертификата в `ca.crt`:

```bash
openssl s_client -connect dc1.example.local:636 </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer
openssl x509 -in /etc/indeed/indeed-pam/ca-certificates/ca.crt -noout -subject
```

```text
subject=CN=dc1.example.local
issuer=CN=example-DC2-CA
subject=CN=example-ROOT-CA                ← в ca.crt лежит другой УЦ
```

## Решение

1. Получите сертификаты УЦ, которыми выпущены LDAPS-сертификаты **всех** контроллеров (корневой и промежуточные). Их экспортируют из оснастки Certification Authority или центра сертификации AD CS в формате Base-64 (`.cer`).
2. Подготовьте отдельный файл с необходимыми сертификатами CA; сохраните существующий файл доверия, так как он может использоваться другими компонентами:

```bash
cat sub-ca.cer root-ca.cer > directory-ca-chain.crt
grep -c 'BEGIN CERTIFICATE' directory-ca-chain.crt
```

3. Если контроллеры выпущены разными УЦ, проверьте цепочки всех УЦ. Добавьте их к существующему набору доверия согласно процедуре своей версии PAM, сохраняя ранее нужные сертификаты.
4. Проверьте подключение к общему имени домена **и** к каждому контроллеру по FQDN:

```bash
for h in example.local dc1.example.local dc2.example.local; do
  echo "== $h"
  openssl s_client -connect $h:636 -servername $h \
    -CAfile /etc/indeed/indeed-pam/ca-certificates/ca.crt -verify_hostname "$h" -verify_return_error </dev/null 2>&1 | grep -E 'Verify return code|verify error'
done
```

Для каждого имени должно быть `Verify return code: 0 (ok)`. Если проверка отдельных контроллеров проходит, а общего имени — нет, проверьте SAN, возвращаемые DNS адреса и доверие для каждого DC. При ошибке имени нужен сертификат с SAN `DNS: example.local`:

```ini
[ alt_names ]
DNS.1 = dc1.example.local
DNS.2 = example.local
```

### Два контроллера и ошибка имени

Если УЦ добавлен, но проверка по общему имени домена не проходит:

```text
curl: (60) SSL: no alternative certificate subject name matches target host name 'example.local'
```

В сертификатах контроллеров нет Subject Alternative Name `example.local`: имена выпущены только на FQDN контроллеров. Два рабочих варианта:

1. **Проверить соединение с конкретным контроллером** (`dc1.example.local`) для диагностики сертификата. Успешная проверка не гарантирует работу импорта и сервисных операций при использовании FQDN контроллера вместо имени домена.
2. **Перевыпустить сертификаты контроллеров** с именами контроллера и домена в SAN (см. `alt_names` выше). Проверьте каждый адрес, который может возвращаться для используемого имени домена: иначе результат будет зависеть от выбранного контроллера.

### Поиск контроллера с подходящим сертификатом

Если в настройках каталога указано DNS-имя домена, а в сертификатах некоторых контроллеров его нет, операции с проверкой имени сертификата могут завершаться ошибкой или работать нестабильно. Сопоставьте адреса, возвращаемые DNS, и сертификат каждого доступного контроллера:

```bash
# 1. Адреса всех контроллеров домена
nslookup example.local

# 2. Проверьте каждый адрес, сохраняя DNS-имя для SNI и проверки SAN
openssl s_client -connect 192.0.2.10:636 -servername example.local \
  -verify_hostname example.local -verify_return_error \
  -CAfile /etc/indeed/indeed-pam/ca-certificates/ca.crt </dev/null
```

Повторите команду с адресом каждого контроллера. Если ни один контроллер не подошёл, остаются три пути:

| Вариант | Комментарий |
| --- | --- |
| Перевыпустить сертификаты LDAPS с именем домена в SAN | Проверьте все контроллеры, на которые может попасть клиент; сертификат должен содержать и FQDN соответствующего DC |
| Проверить обновление PAM | Сверьте изменения для своей версии с поддержкой Indeed |
| Отключить проверку сертификата | небезопасно: соединение уязвимо к атаке MITM |

Для LDAPS Microsoft также требует серверный EKU и соответствующий закрытый ключ. Если на контроллере установлено несколько сертификатов, проверьте, какой именно предъявляется по сети: сертификат в хранилище службы **NTDS** имеет приоритет над хранилищем компьютера. Подробности и порядок поиска нескольких сертификатов — в [документации Microsoft](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/ldap-over-ssl-connection-issues).

Если у каждого контроллера свой издатель (два удостоверяющих центра в одном домене), доверенными нужно сделать сертификаты **обоих** удостоверяющих центров:

```bash
sudo mkdir -p /usr/local/share/ca-certificates/extra
sudo cp dc1-ca.crt dc2-ca.crt /usr/local/share/ca-certificates/extra/
sudo update-ca-certificates
curl -v ldaps://dc2.example.local:636 -u 'app_ldap_pam@example.local'
```

Примените изменения:

```bash
cd /etc/indeed/indeed-pam
sudo bash scripts/stop-pam.sh
sudo bash scripts/run-pam.sh
```

## Параметры подключения к каталогу

`/etc/indeed/indeed-pam/core/appsettings.json` и `/etc/indeed/indeed-pam/idp/appsettings.json`:

```diff
"Id": "ad",
"ConnectorType": "Ldap",
"LdapServerType": "ActiveDirectory",
"Domain": "example.local",
-"Port": 389,
+"Port": 636,
-"SecureSocketLayer": false,
+"SecureSocketLayer": true,
```

## Проверка

- `openssl s_client` и `curl` возвращают успех для домена и каждого контроллера.
- `ldapsearch` с `LDAPTLS_CACERT` выдаёт записи каталога.
- Вход доменного пользователя в консоль PAM работает, в `/etc/indeed/indeed-pam/logs/idp/errors.log` нет ошибок LDAP.

## Источники

- [Indeed PAM: проблемы с LDAPS](https://docs.indeed-id.ru/privileged-access-manager/3.4/problem-solving/)
- [OpenSSL s_client](https://docs.openssl.org/3.0/man1/openssl-s_client/)

- [Indeed Education: диагностика LDAPS в PAM 3.2](https://edu.indeed-id.ru/mod/page/view.php?id=330)
