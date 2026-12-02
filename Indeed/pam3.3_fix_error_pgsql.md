# PAM и PostgreSQL: «расширение uuid-ossp отсутствует» и ошибки подключения к БД

> **Версия:** Indeed PAM 3.2.1–3.3 · **СУБД:** PostgreSQL 16 на отдельном сервере (РЕД ОС 8, пакеты из репозитория ОС и pgdg)

## Ошибка 1. «расширение "uuid-ossp" отсутствует»

### Симптом

`pam-core` падает при старте, при миграции базы:

```text
FATAL|Pam.Web.Api.Program|Stopped program because of exception|
Npgsql.PostgresException (0x80004005): 0A000: расширение "uuid-ossp" отсутствует
Hint: Сначала расширение нужно установить в системе, где работает PostgreSQL.
Where: SQL-оператор: "CREATE EXTENSION IF NOT EXISTS "uuid-ossp""
Routine: parse_extension_control_file
```

`pam-idp` при этом отвечает `Bad Gateway` на обращения к Core.

### Диагностика

Проверьте доступность расширения и базы, используемые вашей установкой. Следующий пример показывает имена баз в одной из схем; создание расширения меняет базу и выполняется только после проверки требований и прав:

```bash
for db in Core CoreJobs Idp IdpJobs ILS; do
  sudo -u postgres psql -d "$db" -c 'CREATE EXTENSION IF NOT EXISTS "uuid-ossp";'
done
```

```text
ОШИБКА: расширение "uuid-ossp" отсутствует
ПОДРОБНОСТИ: Не удалось открыть управляющий файл расширения
"/usr/pgsql-16/share/extension/uuid-ossp.control": Нет такого файла или каталога.
```

(Цикл `for` выполняется в bash, а не внутри `psql`; в `psql` команда `\q` выходит в оболочку.)

Проверьте, откуда запущен сервер и где лежат файлы расширений:

```bash
sudo -u postgres psql -Atc 'show server_version;'
ps -o args= -C postgres | head -n1                 # путь к бинарнику работающего экземпляра
/usr/pgsql-16/bin/pg_config --sharedir              # каталог share работающей сборки
find / -name 'uuid-ossp.control' 2>/dev/null
rpm -qa | grep -i postgresql
```

Если пакет `postgresql-contrib` из репозитория ОС положил файлы в `/usr/share/postgresql-16/`, а работающий сервер (из репозитория pgdg) читает `/usr/pgsql-16/share/extension/`, то расширение «установлено», но сервер его не видит.

### Решение

Подберите contrib-пакет именно для работающей сборки PostgreSQL и её репозитория. Например, имя пакета может быть `postgresql16-contrib`; источник и транзакцию проверьте до установки:

```bash
sudo dnf repoquery --show-duplicates postgresql16-contrib
sudo dnf install postgresql16-contrib --assumeno
```

```text
Установка:   postgresql16-contrib x86_64 16.14-1.red80 updates
Обновление:  postgresql16, postgresql16-libs, postgresql16-server -> 16.14-1.red80
```

Предупреждения вида `failed to link /usr/bin/psql -> /etc/alternatives/pgsql-psql: ... exists and it is not a symlink` при обновлении пакетов не влияют на файлы расширения, но означают, что в `/usr/bin` лежат бинарники от другого источника — проверьте, какой `psql` вы запускаете.

Не копируйте `uuid-ossp.control` и `.so` вручную между каталогами разных сборок: это приводит к несовпадению версий.

Если это требуется для используемой версии PAM, создайте расширение в соответствующих базах; имена в примере замените на фактические:

```bash
for db in Core CoreJobs Idp IdpJobs ILS; do
  sudo -u postgres psql -d "$db" -c 'CREATE EXTENSION IF NOT EXISTS "uuid-ossp";'
done
# ожидается пять строк CREATE EXTENSION
```

```bash
cd /opt/IndeedPAM_3.2.1_RU/indeed-pam        # каталог установки сервера управления
docker compose restart && sleep 30 && docker compose ps
docker compose logs --tail=20 core
docker compose logs --tail=20 idp
```

Проверка в SQL:

```sql
SELECT extname, extversion FROM pg_extension WHERE extname = 'uuid-ossp';
```

## Ошибка 2. «Failed to connect … Connection refused»

```text
Npgsql.NpgsqlException (0x80004005): Failed to connect to 192.0.2.30:5432
 ---> System.Net.Sockets.SocketException (111): Connection refused
```

Последовательность проверки (подробнее — в [статье про обрыв установки на 90%](postgresql_connection_refused_install.md)):

```bash
getent hosts db.example.com                  # на сервере PAM — куда указывает имя СУБД
nc -zv db.example.com 5432
sudo ss -ltnp | grep 5432                    # на сервере БД — на каких адресах слушает PostgreSQL
sudo -u postgres psql -c 'select * from pg_hba_file_rules;'   # порядок и результат разбора pg_hba.conf
```

```text
# pg_hba.conf — правила читаются сверху вниз, срабатывает первое совпадение
# TYPE   DATABASE  USER  ADDRESS         METHOD
hostssl  all       all   192.0.2.0/24    scram-sha-256
host     all       all   192.0.2.0/24    scram-sha-256
```

Если имя СУБД резолвится не в тот адрес, укажите в настройках PAM IP-адрес СУБД. При включённой проверке сертификата в сертификате СУБД должен быть этот IP в SAN, иначе проверка не пройдёт; проверку не отключают.

`hostssl` допускает только TLS-подключения; ошибка `SSL is required` решается настройкой TLS на клиенте и сервере, а не отключением.

## Источники

- [Документация Indeed PAM 3.3 (PDF)](https://docs.indeed-id.ru/privileged-access-manager/assets/IndeedPrivilegedAccessManager3.3.pdf)
- [PostgreSQL: pg_hba.conf](https://www.postgresql.org/docs/16/auth-pg-hba-conf.html)
- [PostgreSQL: uuid-ossp](https://www.postgresql.org/docs/16/uuid-ossp.html)
