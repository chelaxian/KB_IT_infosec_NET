# PostgreSQL HA: диагностика Patroni и etcd

Пошаговая диагностика кластера PostgreSQL под управлением Patroni с etcd в роли DCS (хранилища состояния). Статья помогает определить, где именно сбой: в etcd, в Patroni, в PostgreSQL или в HAProxy. Схема развёртывания описана в статье [Отказоустойчивость PAM: HAProxy, Keepalived, etcd, Patroni](ha_haproxy_patroni_etcd.md).

> **Не удаляйте ключи DCS и каталоги данных как первый шаг.** Сообщения `no good candidates`, `cluster unlocked`, `failed to acquire leader lock` не доказывают, что данные в etcd устарели. Очистка DCS или `patronictl remove` может привести к потере конфигурации кластера и повторному bootstrap с риском двух независимых primary.

## Алгоритм диагностики

```mermaid
flowchart TD
    A[PAM не подключается к БД] --> B{HAProxy: backend master зелёный?}
    B -- нет --> C{patronictl list: есть Leader?}
    B -- да --> Z[Проблема в pg_hba / учётных данных / сети]
    C -- нет --> D{etcd: есть кворум?}
    C -- да --> E[REST API 8008 на лидере и чек HAProxy]
    D -- нет --> F[Восстановите кворум etcd]
    D -- да --> G[Журналы Patroni: lock, pg_rewind, ошибки старта PostgreSQL]
```

## 1. Состояние кластера

```bash
sudo patronictl -c /etc/patroni/patroni.yml list
```

```text
+ Cluster: pg-ha-cluster -------+--------------+-----------+----+-----------+
| Member | Host        | Role         | State     | TL | Lag in MB |
+--------+-------------+--------------+-----------+----+-----------+
| pg01   | 192.0.2.21  | Leader       | running   |  4 |           |
| pg02   | 192.0.2.22  | Sync Standby | streaming |  4 |         0 |
+--------+-------------+--------------+-----------+----+-----------+
```

| Что видите | Что это значит |
| --- | --- |
| один Leader и Sync Standby / Replica `streaming` | видна репликация; дополнительно проверьте DCS, задержку и доступность приложений |
| нет Leader, узлы `running` как Replica | лидерный ключ не захвачен: проверьте кворум etcd и журнал Patroni |
| `State: stopped` / `start failed` | PostgreSQL не стартует: смотрите журнал PostgreSQL, место на диске, права на каталог данных |
| растущий `Lag in MB` | реплика не успевает: сеть, нагрузка, `max_wal_senders` |
| `TL` различается | проверьте историю timeline и журналы; различие само по себе не требует пересоздания реплики |

Через REST API (порт 8008):

```bash
curl -s http://192.0.2.21:8008/patroni | jq '{role,state,timeline,server_version}'
curl -s -o /dev/null -w "master=%{http_code}\n"  http://192.0.2.21:8008/master
curl -s -o /dev/null -w "replica=%{http_code}\n" http://192.0.2.22:8008/replica
curl -s http://192.0.2.21:8008/cluster | jq .
```

## 2. Службы и журналы

```bash
systemctl status patroni etcd --no-pager
journalctl -u patroni --since "1 hour ago" --no-pager | tail -100
journalctl -u etcd    --since "1 hour ago" --no-pager | tail -100
ls -la /var/log/postgresql/ /var/lib/postgresql/14/main/pg_log/ 2>/dev/null
```

Типичные записи в журнале Patroni:

| Сообщение | Причина | Действие |
| --- | --- | --- |
| `Lock owner: None; I am pg02` и дальше `failed to acquire initialize lock` | узел не получает запись в DCS | проверить `etcdctl member list` и доступ к 2379 |
| `ETCD cluster is not accessible`, `Connection refused` | etcd не запущен или адрес/порт не тот | запустить etcd, сверить `etcd.hosts` |
| `no good candidates have been found` | ни один узел не удовлетворяет условиям promotion (лаг, синхронность) | сравнить `patronictl list` и `maximum_lag_on_failover`, не очищать DCS |
| `pg_rewind: could not find common ancestor` | расхождение веток | проверьте роль узла, состояние лидера и резервные копии; при необходимости пересоздайте реплику по процедуре ниже |
| `data directory has invalid permissions` | права на `/var/lib/postgresql/14/main` | `chown -R postgres:postgres`, `chmod 700` |
| `FATAL: no pg_hba.conf entry` | не разрешено подключение с адреса | определить источник `pg_hba` в Patroni, проверить подходящее правило и применить изменение по документации |

## 3. etcd: кворум и здоровье

```bash
# API v2
etcdctl member list
etcdctl cluster-health

# API v3
export ETCDCTL_API=3
EP=http://192.0.2.21:2379,http://192.0.2.22:2379,http://192.0.2.23:2379,http://192.0.2.24:2379
etcdctl --endpoints=$EP endpoint status --write-out=table
etcdctl --endpoints=$EP endpoint health
```

Для четырёхчленного кластера кворум — три живых члена, то есть сбой двух узлов останавливает запись в DCS. Изменяйте состав кластера только по процедуре управления участниками etcd. Сверьте также время на узлах (`chronyc tracking` или `timedatectl`): ошибки времени затрудняют диагностику и могут нарушать работу зависимых компонентов.

Просмотр того, что Patroni хранит в etcd (только чтение):

```bash
ETCDCTL_API=3 etcdctl --endpoints=$EP get --prefix /service/pg-ha-cluster/ --keys-only
```

## 4. PostgreSQL и репликация

```bash
# на лидере
sudo -u postgres psql -c "select client_addr,state,sync_state,write_lag from pg_stat_replication;"
sudo -u postgres psql -c "select pg_is_in_recovery();"     # f = лидер

# на реплике
sudo -u postgres psql -c "select status,received_lsn,latest_end_lsn from pg_stat_wal_receiver;"
sudo -u postgres psql -c "select now()-pg_last_xact_replay_timestamp() as replay_lag;"

df -h /var/lib/postgresql
```

Слоты репликации на лидере (неиспользуемый слот копит WAL и заполняет диск):

```sql
select slot_name,active,pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(),restart_lsn)) as retained
from pg_replication_slots;
```

## 5. Выбор способа восстановления

| Ситуация | Действие |
| --- | --- |
| Плановая смена лидера | `patronictl switchover` |
| Лидер недоступен, реплика исправна | `patronictl failover` либо автоматический failover по `ttl` |
| Реплика отстала или повреждена, лидер исправен | `patronictl reinit <cluster> <member>` |
| Бывший лидер вернулся с расхождением | Patroni может выполнить `pg_rewind` при выполнении его условий; иначе оцените пересоздание реплики |
| Потерян кворум etcd | восстановить членов etcd; `patronictl remove` не использовать |
| Данные потеряны на всех узлах | восстановление из резервной копии по плану, а не повторный bootstrap |

```bash
sudo patronictl -c /etc/patroni/patroni.yml switchover
sudo patronictl -c /etc/patroni/patroni.yml reinit pg-ha-cluster pg02
```

`reinit` удаляет каталог данных указанной реплики и создаёт копию заново: проверьте имя узла и исправность лидера. Команда `patronictl remove` удаляет состояние кластера из DCS и допустима только в запланированной процедуре восстановления.

## 6. Проверка после работ

- ровно один Leader, остальные узлы — Replica/Sync Standby в состоянии `streaming`;
- `curl http://<лидер>:8008/master` возвращает 200, HAProxy показывает backend `master` зелёным;
- PAM подключается к БД через VIP, в консоли управления нет ошибок БД;
- журналы Patroni и etcd не содержат повторяющихся ошибок в течение 15–30 минут.

## Источники

- [Patroni: patronictl](https://patroni.readthedocs.io/en/latest/patronictl.html)
- [Patroni: REST API](https://patroni.readthedocs.io/en/latest/rest_api.html)
- [Patroni: восстановление реплик](https://patroni.readthedocs.io/en/latest/replica_bootstrap.html)
- [etcd: диагностика кластера](https://etcd.io/docs/latest/op-guide/failures/)
- [PostgreSQL: pg_rewind](https://www.postgresql.org/docs/current/app-pgrewind.html)

