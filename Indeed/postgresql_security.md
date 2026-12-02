# Защита PostgreSQL для Indeed PAM

Настройте сетевой доступ, аутентификацию и TLS для базы данных PAM с учётом версии PostgreSQL и схемы развёртывания. В кластере Patroni параметры PostgreSQL и правила доступа могут управляться Patroni: перед изменением определите источник конфигурации.

## Проверка текущих настроек

```sql
SHOW ssl;
SHOW password_encryption;
SHOW hba_file;
SHOW config_file;
SELECT name, setting, source FROM pg_settings
WHERE name IN ('ssl', 'password_encryption', 'log_statement');
SELECT line_number, type, database, user_name, address, auth_method, error
FROM pg_hba_file_rules ORDER BY line_number;
```

Последняя команда показывает ошибки разбора правил; убедитесь, что читаете конфигурацию нужного экземпляра.

## Доступ к базе

Пример ограниченных правил для сервера управления и репликации. Замените роли и адреса на значения своей схемы. Для `hostssl` сначала настройте сертификат сервера и включите TLS.

```text
# TYPE     DATABASE      USER          ADDRESS          METHOD
hostssl    <pam_db>      <pam_user>    192.0.2.31/32    scram-sha-256
hostssl    replication   <repl_user>   192.0.2.22/32    scram-sha-256
```

Правила проверяются сверху вниз; первое совпадение определяет способ аутентификации. При переходе с MD5 сначала убедитесь, что все клиенты поддерживают SCRAM, затем настройте `password_encryption = 'scram-sha-256'`, обновите пароли ролей и измените правила доступа. Проверяйте доступ через отдельное соединение, сохраняя действующий административный сеанс.

## Проверка TLS

Для проверки имени сервера и цепочки CA используйте `verify-full`; имя в сертификате должно соответствовать имени, указанному в подключении.

```bash
psql "host=<имя_сервера> port=5432 dbname=<база> user=<пользователь> sslmode=verify-full sslrootcert=<путь_к_CA>"
```

При подключении через HAProxy выбор имени сертификата и настройка TLS зависят от того, завершается ли TLS на балансировщике или проходит до PostgreSQL.

## Аудит и резервное копирование

- Проверьте права ролей и выдавайте только необходимые разрешения, учитывая требования установщика PAM.
- Настройте хранение журналов и контроль свободного места. `log_statement = all` может записывать чувствительные данные и создавать высокую нагрузку.
- Проверяйте резервные копии восстановлением; репликация не заменяет резервное копирование.
- В Patroni изменяйте динамические параметры через поддерживаемый механизм кластера, а не только в локальном файле PostgreSQL.

## Источники

- [PostgreSQL: правила pg_hba.conf](https://www.postgresql.org/docs/current/auth-pg-hba-conf.html)
- [PostgreSQL: парольная аутентификация](https://www.postgresql.org/docs/current/auth-password.html)
- [PostgreSQL: проверка подлинности сервера](https://www.postgresql.org/docs/current/libpq-ssl.html)
- [Patroni: конфигурация](https://patroni.readthedocs.io/en/latest/patroni_configuration.html)
