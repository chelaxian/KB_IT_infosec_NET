# SSH Proxy: «Unknown error occurred» из-за неполной цепочки доверия

> **Версия:** Indeed PAM 3.4, раздельная установка (сервер управления + сервер доступа) · **Компонент:** `pam-ssh-proxy` на сервере доступа

## Симптом

Сервисные операции и проверка ресурса в консоли работают, ресурс и учётная запись настроены, но подключение пользователя через SSH Proxy сразу закрывается:

```text
C:\> ssh "<пользователь_PAM>#<ресурс>#<ХОСТ>\<учётная_запись>##@<сервер_доступа>" -p 2222
Unknown error occurred.
Connection closed by 192.0.2.18 port 2222
```

Порт доступен (`tnc 192.0.2.18 -P 2222` → `TcpTestSucceeded : True`), SSH Proxy отвечает и запрашивает отпечаток ключа, но авторизация через Core не завершается.

## Диагностика

**1. Контейнеры и порт**

```bash
docker ps -a        # pam-ssh-proxy, pam-gw-service, pam-nginx-access — Up (healthy)
```

```powershell
tnc <сервер_доступа> -P 2222      # доступность порта с рабочей станции
```

**2. Адреса Core и IdP в настройках SSH Proxy**

```bash
cat /etc/indeed/indeed-pam/ssh-proxy/appsettings.json
```

```json
{
  "Settings": {
    "CoreUrl": "https://pam-core.example.com/core",
    "IdpUrl": "https://pam-core.example.com/idp",
    "AccessServerAddress": "pam-gateway.example.com",
    "LogLevel": "TRACE",
    "LogStream": "FILE"
  }
}
```

`LogLevel: "TRACE"` включает расширенный журнал; файлы лежат в `/etc/indeed/indeed-pam/logs/ssh/`.

**3. Health-проверка Core с сервера доступа**

```bash
sudo curl https://pam-core.example.com/core/health \
  --cacert /etc/indeed/indeed-pam/ca-certificates/ca.crt
```

Успешная проверка с хоста подтверждает доступность из этого сетевого пространства; отдельно проверьте контейнер. Типичная ошибка при ручной проверке — опечатка в имени (`pam-core-example.com` вместо `pam-core.example.com` даёт `Could not resolve host`): сверяйте имя с `CoreUrl`.

**4. Та же проверка из контейнера SSH Proxy** (в образе нет `curl`, но есть `wget`):

```bash
docker exec pam-ssh-proxy wget -S -O- 'https://pam-core.example.com/core/health'
```

```text
Connecting to pam-core.example.com (192.0.2.17:443)
error:0A000086:SSL routines:tls_post_process_server_certificate:certificate verify failed
ssl_client: SSL_connect
wget: error getting response: Connection reset by peer
```

`ping` из контейнера успешен, а TLS — нет: проблема в доверии к сертификату, а не в DNS или маршрутизации. Перезапуск `restart-pam.sh` ситуацию не меняет.

**5. Содержимое файла доверенных CA и цепочка сервера**

```bash
openssl x509 -in /etc/indeed/indeed-pam/ca-certificates/ca.crt -noout -subject -issuer -dates
openssl s_client -connect pam-core.example.com:443 -servername pam-core.example.com -showcerts </dev/null
grep -c 'BEGIN CERTIFICATE' /etc/indeed/indeed-pam/ca-certificates/ca.crt
```

Цепочка сервера состояла из двух УЦ: подчинённого (`CN=Example-SUB-CA`, выпустил сертификат Core) и корневого (`CN=Example-ROOT-CA`). В `ca.crt` на сервере доступа лежал только подчинённый: `grep -c` вернул `1` вместо `2`. На сервере управления файл уже содержал оба сертификата, на сервер доступа его не скопировали.

## Решение

Добавьте корневой сертификат **в конец** `ca.crt`:

```bash
sudo install -m 0600 /etc/indeed/indeed-pam/ca-certificates/ca.crt /root/pam-ca-backup.crt
# После проверки источника и цепочки добавьте корневой CA к рабочему набору:
sudo sh -c 'cat root-ca.crt >> /etc/indeed/indeed-pam/ca-certificates/ca.crt'
```

Итоговый файл:

```text
-----BEGIN CERTIFICATE-----
...подчинённый УЦ (CN=Example-SUB-CA)...
-----END CERTIFICATE-----
-----BEGIN CERTIFICATE-----
...корневой УЦ (CN=Example-ROOT-CA)...
-----END CERTIFICATE-----
```

Перезапустите компоненты и повторите проверку из контейнера:

```bash
cd /etc/indeed/indeed-pam
sudo bash scripts/restart-pam.sh
docker exec pam-ssh-proxy wget -S -O- 'https://pam-core.example.com/core/health'
```

```text
HTTP/1.1 200 OK
{"Status":"Healthy","Entries":{"core-main-db":{"Status":"Healthy"},"core-jobs-db":{"Status":"Healthy"}}}
```

После этого SSH-подключение через PAM заработало.

## Проверка

- `wget` из `pam-ssh-proxy` возвращает `200 OK` и `"Status":"Healthy"`.
- Команда `ssh "...@<сервер_доступа>" -p 2222` открывает оболочку целевого ресурса.
- В журнале `/etc/indeed/indeed-pam/logs/ssh/` нет ошибок проверки сертификата, в аудите PAM появилась сессия.

> Предупреждения `restart-pam.sh` вида `Cannot copy to bundle: /usr/local/share/ca-certificates/backup` и `does not contain exactly one certificate` означают, что в `ca-certificates/` лежат посторонние файлы и каталоги (например, `backup`). Храните резервные копии вне этого каталога.

## Источники

- [Indeed PAM 3.4: журналы](https://docs.indeed-id.ru/privileged-access-manager/3.4/problem-solving/logs/main-module-log/)
- [Indeed PAM 3.4: сертификаты](https://docs.indeed-id.ru/privileged-access-manager/3.4/preparation-for-installation/certificates/)
