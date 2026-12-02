# Установка PAM: обрыв на 90% и «Connection refused» при подключении к PostgreSQL

> **Версия:** Indeed PAM 3.2.1, Linux (Astra Linux), внешняя СУБД PostgreSQL 12+ · **Шаг мастера:** `90#Start PAM and healthcheck`

## Симптом

Мастер установки доходит до 90% и завершается ошибкой. Консоль `https://<fqdn>/mc` не открывается: на странице ошибка, в `docker ps` контейнеры `pam-core`, `pam-idp`, `pam-ls` стартуют и сразу завершаются. В логах:

```text
ERROR|Idp.Server.Program|Stopped server because of exception|
Npgsql.NpgsqlException (0x80004005): Failed to connect to 192.0.2.30:5432
 ---> System.Net.Sockets.SocketException (111): Connection refused
   at Npgsql.Internal.NpgsqlConnector.RawOpen(...)
   at Idp.Server.Program.InitializeDatabase(IServiceProvider serviceProvider)
```

Аналогичные ошибки пишут `Pam.Web.Api.Program` (Core) и LogServer (не может выполнить миграцию БД).

## Диагностика

Логи компонентов — в `/etc/indeed/indeed-pam/logs/` (каталоги `mc`, `idp`, `core`, `ls`):

```bash
tail -n 50 /etc/indeed/indeed-pam/logs/idp/errors.log
docker ps -a
```

`Connection refused` (а не timeout) указывает, что TCP-соединение активно отклонено: проверьте адрес, слушающий порт и сетевые устройства, которые могут отправлять reject. Проверка с сервера PAM:

```bash
nc -zv 192.0.2.30 5432
getent hosts db.example.com          # куда на самом деле резолвится имя СУБД
psql "host=192.0.2.30 port=5432 dbname=postgres user=<пользователь>" -c 'select version();'
```

На сервере СУБД:

```bash
sudo ss -ltnp | grep 5432             # на каких адресах слушает PostgreSQL
sudo -u postgres psql -c 'show listen_addresses;'
sudo -u postgres psql -c 'show hba_file;'
```

## Причины и исправления

### 1. PostgreSQL слушает только localhost

По умолчанию `listen_addresses = 'localhost'`. Подключение по IP-адресу сервера отклоняется. В `postgresql.conf` значение должно быть раскомментировано и **в кавычках**:

```diff
-#listen_addresses = 'localhost'
+listen_addresses = '*'
```

Без кавычек (`listen_addresses = *`) конфигурация считается некорректной: PostgreSQL не стартует или игнорирует параметр.

### 2. pg_hba.conf не пускает серверы PAM

Для подключения с серверов управления и доступа добавьте правила (адреса замените на свои):

```text
# TYPE   DATABASE  USER  ADDRESS            METHOD
# Для TLS, до любых более широких правил host:
hostssl  <pam_db>  <pam_user>  192.0.2.31/32  scram-sha-256
```

Для `hostssl` на сервере PostgreSQL должны быть настроены TLS и сертификаты. Правила обрабатываются по порядку: более раннее правило `host` также совпадает с TLS-подключением и может сделать последующее `hostssl` недостижимым. Настройте проверку CA и имени сервера в соответствии с возможностями клиента.

```bash
sudo systemctl restart postgresql      # listen_addresses требует перезапуска
sudo -u postgres psql -c 'select pg_reload_conf();'   # pg_hba достаточно перечитать
```

### 3. Имя СУБД резолвится не в тот адрес

В разобранном случае после правки `postgresql.conf` и `pg_hba.conf` ошибка не ушла: DNS-имя СУБД указывало на другой адрес. Проверьте `getent hosts <имя>` и, если резолвинг неверный, укажите в мастере **IP-адрес СУБД** вместо имени (или исправьте запись DNS / `extra_hosts` в compose-файлах).

## Требования к версии PostgreSQL

Поддерживаемые версии PostgreSQL зависят от выпуска PAM; сверяйте их с документацией используемой версии. На Astra Linux подходящие версии находятся в расширенном репозитории; СУБД не обязана быть на тех же серверах, что и PAM — её можно развернуть на отдельной ВМ.

## Проверка

```bash
sudo bash /etc/indeed/indeed-pam/scripts/run-pam.sh
docker ps          # core, idp, ls, mc, uc — Up (healthy)
```

Консоль `https://<fqdn>/mc` открывается и показывает форму входа.

## Источники

- [Indeed PAM 3.2: установка и требования к СУБД](https://docs.indeed-id.ru/privileged-access-manager/3.2/intro/)
- [PostgreSQL: listen_addresses](https://www.postgresql.org/docs/current/runtime-config-connection.html)
- [PostgreSQL: pg_hba.conf](https://www.postgresql.org/docs/current/auth-pg-hba-conf.html)
