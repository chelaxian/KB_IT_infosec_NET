# Отказоустойчивость Indeed PAM: HAProxy, Keepalived, etcd, Patroni и PostgreSQL

Схема отказоустойчивости для компонентов PAM и базы данных: два узла HAProxy с общим виртуальным адресом (Keepalived), кластер PostgreSQL под управлением Patroni и распределённое хранилище состояния etcd. Примеры показывают устройство схемы и требуют адаптации к версии PAM и окружению.

> Значения в угловых скобках `<…>` замените на свои.

## Архитектура

```mermaid
flowchart TB
    U[Пользователи и администраторы] -->|443 / 2222 / 3389| VIP{{VIP 192.0.2.10<br/>Keepalived}}
    VIP --> HA1[ha1: HAProxy + etcd]
    VIP -.резерв.-> HA2[ha2: HAProxy + etcd]
    HA1 & HA2 -->|443 /core /idp /mc /uc| MG[mgmt1, mgmt2<br/>серверы управления]
    HA1 & HA2 -->|22 / 3389| AC[acsrv1, acsrv2<br/>серверы доступа]
    HA1 & HA2 -->|5432 → только лидер| PG1[(pg01<br/>Patroni + PostgreSQL + etcd)]
    HA1 & HA2 -->|5432 → только лидер| PG2[(pg02<br/>Patroni + PostgreSQL + etcd)]
    PG1 <-->|синхронная репликация| PG2
    PG1 & PG2 <-->|DCS: 2379 / 2380| ETCD[(etcd кластер)]
```

| Узел | Адрес | Роли |
| --- | --- | --- |
| VIP | 192.0.2.10 | общий адрес, который держит Keepalived |
| ha1 | 192.0.2.23 | HAProxy, Keepalived (MASTER), etcd |
| ha2 | 192.0.2.24 | HAProxy, Keepalived (BACKUP), etcd |
| pg01 | 192.0.2.21 | PostgreSQL 14, Patroni, etcd |
| pg02 | 192.0.2.22 | PostgreSQL 14, Patroni, etcd |
| pam-mgmt1/2 | 192.0.2.31, .32 | серверы управления (Core, IdP, MC, UC) |
| pam-acsrv1/2 | 192.0.2.41, .42 | серверы доступа (SSH Proxy, RDP Gateway) |

### Порты на HAProxy

| Порт | Назначение | Режим |
| --- | --- | --- |
| 443 | веб-интерфейсы и API PAM (TLS-терминация на HAProxy) | http |
| 2222 | SSH Proxy (должен отличаться от порта SSH самого узла) | tcp |
| 3389 | RDP Gateway | tcp |
| 5432 | запись в PostgreSQL через backend лидера Patroni | tcp |
| 25432 | чтение с реплики | tcp |
| 80 / 81 | pgAdmin на лидере / на реплике | http |
| 8080 | статистика HAProxy, только локально | http |

## Подготовка узлов

Исходный пример использовал Debian 11 (Bullseye) и PostgreSQL 14. Версии пакетов и поддержка ОС зависят от выпуска PAM и выбранного дистрибутива. На узлах подготовьте пакеты и индивидуальные имена:

```bash
sudo apt update
sudo apt install -y sudo nano iptables net-tools htop mc

# имя хоста и статический IPv4 (настройте адресацию согласно сети)
sudo hostnamectl set-hostname "<имя_текущего_узла>" --static
hostname -f
```

Заполните `/etc/hosts` одинаково на **всех** серверах:

```text
192.0.2.10  haproxy     haproxy.example.lab
192.0.2.21  pg01        pg01.example.lab
192.0.2.22  pg02        pg02.example.lab
192.0.2.23  ha1         ha1.example.lab
192.0.2.24  ha2         ha2.example.lab
192.0.2.31  pam-mgmt1   pam-mgmt1.example.lab
192.0.2.32  pam-mgmt2   pam-mgmt2.example.lab
192.0.2.41  pam-acsrv1  pam-acsrv1.example.lab
192.0.2.42  pam-acsrv2  pam-acsrv2.example.lab
```

Правило для учётной записи администратора (только на время развёртывания; ограничьте после установки):

```bash
sudo visudo -f /etc/sudoers.d/ops
# <admin_user>  ALL=(ALL) NOPASSWD:ALL
```

Настройте сетевые правила для требуемых портов и VRRP в соответствии со схемой вашей сети.

> Примеры etcd используют HTTP и подходят для изолированной лабораторной сети. Для рабочей среды настройте TLS и взаимную аутентификацию клиентов и узлов согласно [документации etcd](https://etcd.io/docs/v3.5/op-guide/security/).

> Примеры требуют проверки в изолированном стенде с выбранными версиями компонентов; параметры путей, аутентификации и проверок состояния зависят от схемы PAM.

### Зависимости и границы отказа

| Сбой | Последствие в приведённом примере |
| --- | --- |
| Один из четырёх участников etcd | Остаются три участника: кворум сохраняется при исправной связи |
| Два участника etcd | Остаются два из четырёх: запись в DCS недоступна до восстановления кворума |
| Один HAProxy | VIP может перейти на второй узел при исправном VRRP и проверке процесса |
| Лидер PostgreSQL | Patroni выбирает подходящую реплику при наличии кворума и выполнении условий переключения |

Размещение etcd на серверах HAProxy и PostgreSQL создаёт общие точки отказа. До внедрения проверьте комбинации отказов узлов, сети и площадок. Репликация PostgreSQL и резервирование компонентов PAM не заменяют резервное копирование и проверку восстановления.

## 1. etcd

Четыре узла (pg01, pg02, ha1, ha2) образуют кластер etcd. Кворум — большинство участников: для четырёх членов нужны три, поэтому кластер выдерживает отказ одного. Три участника также выдерживают отказ одного; пять — двух. Для новой схемы выбирайте нечётное число членов с учётом независимости площадок и серверов.

```bash
sudo apt-get install -y etcd
sudo mv /etc/default/etcd /etc/default/etcd.bak
sudo nano /etc/default/etcd
```

Пример `/etc/default/etcd` для **ha1**; на остальных меняются `ETCD_NAME` и два адреса узла:

```ini
#[Member]
ETCD_NAME="ha1.example.lab"
ETCD_LISTEN_CLIENT_URLS="http://0.0.0.0:2379"
ETCD_LISTEN_PEER_URLS="http://0.0.0.0:2380"
ETCD_DATA_DIR="/var/lib/etcd"
ETCD_HEARTBEAT_INTERVAL="1000"
ETCD_ELECTION_TIMEOUT="5000"
#[Clustering]
ETCD_INITIAL_ADVERTISE_PEER_URLS="http://192.0.2.23:2380"
ETCD_ADVERTISE_CLIENT_URLS="http://192.0.2.23:2379"
ETCD_INITIAL_CLUSTER="pg01.example.lab=http://192.0.2.21:2380,pg02.example.lab=http://192.0.2.22:2380,ha1.example.lab=http://192.0.2.23:2380,ha2.example.lab=http://192.0.2.24:2380"
ETCD_INITIAL_CLUSTER_TOKEN="pgs-failover"
ETCD_INITIAL_CLUSTER_STATE="new"
```

| Параметр | На каждом узле |
| --- | --- |
| `ETCD_NAME` | FQDN этого узла |
| `ETCD_INITIAL_ADVERTISE_PEER_URLS` | IP этого узла, порт 2380 |
| `ETCD_ADVERTISE_CLIENT_URLS` | IP этого узла, порт 2379 |
| `ETCD_INITIAL_CLUSTER` | одинаково на всех узлах |

Запуск подготовленного нового кластера:

```bash
sudo systemctl enable --now etcd
```

Существующий каталог данных etcd сохраняйте: его удаление требует отдельной процедуры восстановления кластера.

Проверка:

```bash
etcdctl member list
etcdctl cluster-health
# etcd v3:
ETCDCTL_API=3 etcdctl --endpoints=http://192.0.2.21:2379,http://192.0.2.22:2379,http://192.0.2.23:2379,http://192.0.2.24:2379 endpoint health
```

> Конфиг Patroni ниже использует секцию `etcd` (API v2). Для неё нужен совместимый сервер etcd с включённым v2 API: начиная с etcd 3.6 включить v2 store нельзя. Для нового кластера используйте etcd v3 и секцию `etcd3`; v2 и v3 используют разные пространства ключей. Простая замена имени секции в существующем кластере не переносит состояние: требуется отдельная процедура миграции. См. [изменения etcd 3.6](https://etcd.io/blog/2025/announcing-etcd-3.6/).

## 2. PostgreSQL

Установка только на **pg01** и **pg02**. Службой PostgreSQL будет управлять Patroni. Пример рассчитан на выделенные узлы нового кластера: пакет PostgreSQL может автоматически создать собственный кластер `14/main`. Проверьте его через `pg_lsclusters` и остановите только после того, как убедитесь, что он не используется. Patroni использует отдельный пустой каталог `/var/lib/postgresql/14/patroni`; существующие данные не удаляйте.

```bash
sudo sh -c 'echo "deb http://apt.postgresql.org/pub/repos/apt $(lsb_release -cs)-pgdg main" > /etc/apt/sources.list.d/pgdg.list'
wget --quiet -O - https://www.postgresql.org/media/keys/ACCC4CF8.asc | sudo gpg --dearmor -o /etc/apt/trusted.gpg.d/pgdg.gpg
sudo apt-get update
sudo apt-get -y install postgresql-14

pg_lsclusters
# Только для неиспользуемого кластера, автоматически созданного пакетом:
sudo pg_ctlcluster 14 main stop
sudo sed -i "s/^auto$/manual/" /etc/postgresql/14/main/start.conf

sudo install -d -o postgres -g postgres -m 700 /var/lib/postgresql/14/patroni

```

## 3. Patroni

```bash
sudo apt install -y python3-pip
sudo python3 -m pip install psycopg2-binary
sudo pip3 install "patroni[etcd]==3.3.8"  # исторический пример с etcd API v2

sudo mkdir /etc/patroni
sudo chown postgres:postgres /etc/patroni
sudo chmod 700 /etc/patroni
```

### Служба systemd

```bash
sudo systemctl edit --full --force patroni.service
```

```ini
[Unit]
Description=Runners to orchestrate a high-availability PostgreSQL
After=syslog.target network.target

[Service]
Type=simple
User=postgres
Group=postgres
ExecStart=/usr/local/bin/patroni /etc/patroni/patroni.yml
ExecReload=/bin/kill -s HUP $MAINPID
# останавливаем только процесс Patroni, он корректно остановит PostgreSQL
KillMode=process
TimeoutSec=30
# не перезапускать автоматически: после сбоя узел нужно осмотреть вручную
Restart=no

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable patroni
```

### Конфигурация `/etc/patroni/patroni.yml` (pg01)

```yaml
scope: pg-ha-cluster
name: pg01                     # на pg02: pg02

log:
  level: WARNING
  format: '%(asctime)s %(levelname)s: %(message)s'
  dir: /var/log/postgresql
  file_num: 4
  file_size: 25000000

restapi:
  listen: 0.0.0.0:8008
  connect_address: 192.0.2.21:8008        # IP этого узла

etcd:
  hosts:
    - 192.0.2.21:2379
    - 192.0.2.22:2379
    - 192.0.2.23:2379
    - 192.0.2.24:2379

bootstrap:
  dcs:
    ttl: 30
    loop_wait: 10
    retry_timeout: 10
    maximum_lag_on_failover: 1048576
    synchronous_mode: true
    synchronous_mode_strict: false
    postgresql:
      use_pg_rewind: true
      use_slots: true
      parameters:
        max_connections: 200
        shared_buffers: 2GB
        effective_cache_size: 6GB
        maintenance_work_mem: 512MB
        checkpoint_completion_target: 0.7
        wal_buffers: 16MB
        default_statistics_target: 100
        random_page_cost: 1.1
        effective_io_concurrency: 200
        work_mem: 2621kB
        min_wal_size: 1GB
        max_wal_size: 4GB
        wal_level: replica
        wal_log_hints: on
        max_wal_senders: 10
        max_replication_slots: 10
        wal_keep_size: 128MB
        logging_collector: on
        log_destination: csvlog
        log_directory: pg_log
        log_min_messages: warning
        log_min_error_statement: error
        log_min_duration_statement: 1000
  initdb:
    - encoding: UTF8
    - data-checksums
  pg_hba:
    - host replication repl 192.0.2.0/24 md5
    - host all postgres 192.0.2.0/24 md5
    - host all IPAMSQLServiceOps 192.0.2.0/24 md5
  users:
    IPAMSQLServiceOps:
      password: <ПАРОЛЬ_УЗ_PAM>
      options: [createrole, createdb]
    postgres:
      password: <ПАРОЛЬ_POSTGRES>
      options: [createrole, createdb]
    repl:
      password: <ПАРОЛЬ_РЕПЛИКАЦИИ>
      options: [replication]

postgresql:
  listen: 0.0.0.0:5432
  connect_address: 192.0.2.21:5432        # IP этого узла
  data_dir: /var/lib/postgresql/14/patroni
  bin_dir: /usr/lib/postgresql/14/bin
  config_dir: /var/lib/postgresql/14/patroni
  pgpass: /var/lib/postgresql/.pgpass
  pg_hba:
    - local all all peer
    - host all IPAMSQLServiceOps 192.0.2.0/24 md5
    - host all postgres 192.0.2.0/24 md5
    - host replication repl 192.0.2.0/24 md5
  authentication:
    replication:
      username: repl
      password: <ПАРОЛЬ_РЕПЛИКАЦИИ>
    superuser:
      username: postgres
      password: <ПАРОЛЬ_POSTGRES>
  parameters:
    unix_socket_directories: '/var/run/postgresql'
```

Пример использует Patroni 3.3.8: `bootstrap.users` устарел с версии 3.2 и удалён в 4.0. Для Patroni 4.x создавайте дополнительные роли отдельным скриптом `bootstrap.post_bootstrap` или после инициализации кластера; проверьте совместимость версий компонентов и требования PAM. См. [примечания к выпускам Patroni](https://patroni.readthedocs.io/en/latest/releases.html).

`bootstrap.dcs` применяется только при первичной инициализации; параметры работающего кластера меняйте через `patronictl edit-config`. См. [конфигурацию Patroni](https://patroni.readthedocs.io/en/latest/patroni_configuration.html).

На что обратить внимание:

| Параметр | Почему важно |
| --- | --- |
| `connect_address` | должен быть реальным адресом узла, а не `0.0.0.0`: по нему HAProxy и второй узел подключаются к этому серверу |
| `authentication.superuser` | допускается один суперпользователь; повтор ключа в YAML перезаписывает предыдущее значение |
| `pg_hba` | ограничивайте подсетью узлов PAM и кластера, а не `0.0.0.0/0` |
| `synchronous_mode: true` | при `synchronous_mode_strict: false` запись может продолжиться без синхронной реплики; оцените риск потери данных |
| `use_pg_rewind`, `wal_log_hints` | позволяют вернуть бывший лидер в кластер без полной копии |
| `log_statement: all` | не включайте в эксплуатации: журнал быстро растёт и содержит данные запросов |
| `wal_keep_segments` | в PostgreSQL 13+ используйте `wal_keep_size` |

Если нужно архивировать WAL, добавьте в блок `postgresql.parameters` `archive_mode: on`, `archive_command: /usr/local/bin/copy_wal.sh %p %f` и `archive_timeout: 600` и убедитесь, что скрипт существует и исполняемый.

### Первый запуск

Сначала запустите Patroni на одном узле, дождитесь роли `Leader` и только потом на втором:

```bash
sudo systemctl start patroni
sudo systemctl status patroni
sudo patronictl -c /etc/patroni/patroni.yml list
```

Ожидаемый результат:

```text
+ Cluster: pg-ha-cluster ----+--------------+-----------+----+-----------+
| Member | Host         | Role         | State     | TL | Lag in MB |
+--------+--------------+--------------+-----------+----+-----------+
| pg01   | 192.0.2.21   | Leader       | running   |  1 |           |
| pg02   | 192.0.2.22   | Sync Standby | streaming |  1 |         0 |
+--------+--------------+--------------+-----------+----+-----------+
```

## 4. HAProxy

Устанавливается на **ha1** и **ha2**. Сертификат для TLS на фронтенде хранится в формате PEM (ключ + сертификат + цепочка):

```bash
sudo apt install -y haproxy

# из PFX в PEM для HAProxy
openssl pkcs12 -in haproxy.pfx -nocerts -out haproxy.key
openssl pkcs12 -in haproxy.pfx -clcerts -nokeys -out haproxy.crt
openssl rsa -in haproxy.key -out haproxy_decrypted.key
cat haproxy_decrypted.key haproxy.crt <цепочка_CA>.crt | sudo tee /etc/haproxy/haproxy.pem >/dev/null
sudo chmod 600 /etc/haproxy/haproxy.pem

# корпоративный CA: для проверки серверов за HAProxy
openssl x509 -inform DER -in example-ca.cer -out example-ca.crt   # если CA в DER
sudo cp example-ca.crt /usr/share/ca-certificates/
sudo dpkg-reconfigure ca-certificates
```

Конфиг `/etc/haproxy/haproxy.cfg` одинаков на ha1 и ha2:

```haproxy
global
    log         /dev/log local2
    chroot      /var/lib/haproxy
    pidfile     /var/run/haproxy.pid
    maxconn     4000
    user        haproxy
    group       haproxy
    daemon
    stats socket /var/lib/haproxy/stats
    stats timeout 30s

defaults
    mode                    tcp
    log                     global
    option                  dontlognull
    option                  redispatch
    balance                 roundrobin
    retries                 3
    timeout connect         10s
    timeout client          1h
    timeout server          1h

listen stats
    mode http
    bind 127.0.0.1:8080
    stats enable
    stats uri /haproxy
    stats auth <ПОЛЬЗОВАТЕЛЬ>:<ПАРОЛЬ>
    stats hide-version
    stats refresh 3s
    timeout client 5m
    timeout server 5m

#---------------- PAM: веб-компоненты -----------------
frontend frontend_pam
    mode http
    bind *:443 ssl crt /etc/haproxy/haproxy.pem
    option forwardfor
    acl url_core path_beg /pam/core
    acl url_idp  path_beg /pam/idp
    acl url_mc   path_beg /pam/mc
    acl url_uc   path_beg /pam/uc
    use_backend backend_api if url_core
    use_backend backend_idp if url_idp
    use_backend backend_mc  if url_mc
    use_backend backend_uc  if url_uc

#---------------- PAM: SSH и RDP -----------------
frontend frontend_sshp
    mode tcp
    bind *:2222            # не должен совпадать с портом SSH самого узла
    option tcplog
    default_backend backend_sshp

frontend frontend_gw
    mode tcp
    bind *:3389
    option tcplog
    tcp-request inspect-delay 2000
    tcp-request content accept if RDP_COOKIE
    default_backend backend_gw

#---------------- PostgreSQL + Patroni -----------------
frontend ft_pga_master
    mode http
    bind *:80
    option forwardfor
    default_backend pga_master

frontend ft_pga_slave
    mode http
    bind *:81
    option forwardfor
    default_backend pga_slave

frontend ft_master
    mode tcp
    bind *:5432
    default_backend master

frontend ft_slave
    mode tcp
    bind *:25432
    default_backend slave

#---------------- Backends: PAM -----------------
backend backend_sshp
    mode tcp
    balance leastconn
    option tcp-check
    tcp-check connect port 22
    timeout server 30m
    timeout connect 5000
    server gw1 pam-acsrv1.example.lab:22 weight 10 check
    server gw2 pam-acsrv2.example.lab:22 weight 10 check

backend backend_gw
    mode tcp
    balance leastconn
    option tcp-check
    tcp-check connect port 3389
    stick-table type ip size 1m expire 12h
    stick on src
    default-server inter 3000 rise 2 fall 3
    server gw1 pam-acsrv1.example.lab:3389 weight 10 check
    server gw2 pam-acsrv2.example.lab:3389 weight 10 check

backend backend_api
    mode http
    balance source
    option prefer-last-server
    option httpchk GET /pam/core/health
    server srv1 pam-mgmt1.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt1.example.lab check inter 3000 fall 3
    server srv2 pam-mgmt2.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt2.example.lab check inter 3000 fall 3

backend backend_idp
    mode http
    balance source
    option prefer-last-server
    option httpchk GET /pam/idp
    server srv1 pam-mgmt1.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt1.example.lab check inter 3000 fall 3
    server srv2 pam-mgmt2.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt2.example.lab check inter 3000 fall 3

backend backend_mc
    mode http
    balance source
    option prefer-last-server
    option httpchk GET /pam/mc
    server srv1 pam-mgmt1.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt1.example.lab check inter 3000 fall 3
    server srv2 pam-mgmt2.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt2.example.lab check inter 3000 fall 3

backend backend_uc
    mode http
    balance source
    option prefer-last-server
    option httpchk GET /pam/uc
    server srv1 pam-mgmt1.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt1.example.lab check inter 3000 fall 3
    server srv2 pam-mgmt2.example.lab:443 ssl verify required ca-file /usr/share/ca-certificates/example-ca.crt verifyhost pam-mgmt2.example.lab check inter 3000 fall 3

#---------------- Backends: PostgreSQL -----------------
backend pga_master
    mode http
    option httpchk GET /master
    http-check expect status 200
    default-server inter 3s fall 3 rise 2 on-marked-down shutdown-sessions
    server pga1 192.0.2.21:80 maxconn 3000 check port 8008
    server pga2 192.0.2.22:80 maxconn 3000 check port 8008

backend pga_slave
    mode http
    option httpchk GET /replica
    http-check expect status 200
    default-server inter 3s fall 3 rise 2 on-marked-down shutdown-sessions
    server pga1 192.0.2.21:80 maxconn 3000 check port 8008
    server pga2 192.0.2.22:80 maxconn 3000 check port 8008

backend master
    mode tcp
    option httpchk GET /master
    http-check expect status 200
    default-server inter 3s fall 3 rise 2 on-marked-down shutdown-sessions
    server pg01 192.0.2.21:5432 maxconn 3000 check port 8008
    server pg02 192.0.2.22:5432 maxconn 3000 check port 8008

backend slave
    mode tcp
    option httpchk GET /replica
    http-check expect status 200
    default-server inter 3s fall 3 rise 2 on-marked-down shutdown-sessions
    server pg01 192.0.2.21:5432 maxconn 3000 check port 8008
    server pg02 192.0.2.22:5432 maxconn 3000 check port 8008
```

Как это работает: HAProxy опрашивает REST API Patroni (порт 8008). Адрес `/master` отвечает кодом 200 только на лидере, `/replica` — только на реплике, поэтому HAProxy направляет новые подключения на узлы, прошедшие соответствующую проверку. Состояние backends обновляется с интервалом healthcheck; при переключении возможен перерыв и разрыв существующих подключений. При смене лидера `on-marked-down shutdown-sessions` закрывает сессии к старому узлу.

> Пути `/pam/core`, `/pam/idp`, `/pam/mc`, `/pam/uc` соответствуют схеме со службами под `/pam`. В установках на Linux версии 3.2–3.4 используются пути `/core`, `/idp`, `/mc`, `/uc` (например, `https://<fqdn>/idp/health`): проверьте URL своей версии и поправьте `path_beg` и `httpchk`.

> TCP-проверка подтверждает только доступность порта. Для HTTPS-бэкендов настройте проверку цепочки и имени сервера (`verifyhost`), а при необходимости SNI; сверьте синтаксис с версией HAProxy.

Проверка конфига и запуск:

```bash
sudo haproxy -c -V -f /etc/haproxy/haproxy.cfg
sudo systemctl restart haproxy
sudo systemctl enable haproxy
```

## 5. Keepalived

Виртуальный адрес держит работающий HAProxy: скрипт проверяет процесс, и при его падении VIP переходит на второй узел.

```bash
sudo apt install -y keepalived
```

**ha1** (`/etc/keepalived/keepalived.conf`):

```text
global_defs {
  router_id ha1
}
vrrp_script haproxy {
  script "killall -0 haproxy"
  interval 2
  weight -20
}
vrrp_instance 50 {
  virtual_router_id 50
  advert_int 1
  priority 100
  state MASTER
  interface ens160              # имя сетевого интерфейса узла
  virtual_ipaddress {
    192.0.2.10 dev ens160
  }
  track_script {
    haproxy
  }
}
```

**ha2**: те же параметры, но `router_id ha2`, `state BACKUP` и `priority 90`.

> В исходной схеме на обоих узлах стоял `priority 50`. Задайте разные значения (например, 100 и 90): при равном приоритете выбор мастера определяется адресами и может «прыгать».

```bash
sudo systemctl enable --now keepalived
ip -br addr show ens160        # на ha1 должен быть 192.0.2.10
```

## 6. Подключение PAM

В настройках PAM все обращения идут на VIP или его имя, а не на конкретные серверы:

| Что | Куда |
| --- | --- |
| Адрес Core / IdP для шлюзов и пользователей | `https://haproxy.example.lab` (443) |
| Хост СУБД в Core и IdP | `haproxy.example.lab`, порт `5432` |
| Подключение пользователей по SSH | `haproxy.example.lab:2222` |
| RDP через шлюз | `haproxy.example.lab:3389` |
| Учётная запись PAM в СУБД | `IPAMSQLServiceOps` |

Сертификат TLS на HAProxy должен содержать DNS-имя, используемое клиентами, в SAN. Для серверов управления `ca-file` задаёт доверенную цепочку, а `verifyhost` в примере проверяет имя сертификата; SNI настройте в зависимости от конфигурации backend.

Перед установкой компонентов проверьте доступность с каждого сервера:

```powershell
# Windows
tnc -ComputerName haproxy.example.lab -Port 443
tnc -ComputerName haproxy.example.lab -Port 5432
```

```bash
# Linux
nc -vz haproxy.example.lab 443
nc -vz haproxy.example.lab 5432
```

## Проверка отказоустойчивости

| Тест | Как выполнить | Ожидаемый результат |
| --- | --- | --- |
| Лидер PostgreSQL | `sudo patronictl -c /etc/patroni/patroni.yml switchover` | роли меняются, `patronictl list` показывает одного Leader, PAM продолжает работать |
| Аварийный отказ | `sudo systemctl stop patroni` на лидере | при наличии кворума и подходящей реплики происходит переключение; время зависит от состояния и настроек |
| Возврат узла | `sudo systemctl start patroni` на бывшем лидере | проверьте журнал и состояние реплики; возврат зависит от возможности pg_rewind |
| HAProxy | `sudo systemctl stop haproxy` на ha1 | VIP переходит на ha2, веб-интерфейс остаётся доступным |
| Сервер управления | выключить mgmt1 | HAProxy исключает его по `httpchk`, запросы идут на mgmt2 |
| etcd | остановить один член кластера | кластер сохраняет кворум, `patronictl list` работает |

Команды для оценки состояния:

```bash
# роль и состояние через REST API
curl -s http://192.0.2.21:8008/patroni | jq .
curl -s -o /dev/null -w '%{http_code}\n' http://192.0.2.21:8008/master
curl -s -o /dev/null -w '%{http_code}\n' http://192.0.2.22:8008/replica

# кто лидер из HAProxy
psql -h haproxy.example.lab -p 5432 -U postgres -c "select pg_is_in_recovery();"   # false = лидер

# журналы
journalctl -u patroni --since "30 min ago"
journalctl -u keepalived --since "30 min ago"
```

Страница статистики HAProxy: `http://haproxy.example.lab:8080/haproxy`. Зелёные строки в блоке `master` — один сервер, в `slave` — другой.

## Ручное управление кластером

```bash
patronictl -c /etc/patroni/patroni.yml list
patronictl -c /etc/patroni/patroni.yml switchover        # плановая смена лидера
patronictl -c /etc/patroni/patroni.yml failover          # когда лидер недоступен
patronictl -c /etc/patroni/patroni.yml reinit pg-ha-cluster pg02   # пересоздать реплику с лидера
patronictl -c /etc/patroni/patroni.yml edit-config       # параметры DCS
patronictl -c /etc/patroni/patroni.yml restart pg-ha-cluster pg02
```

Для пересоздания выбранной реплики используйте процедуру `reinit` после проверки роли узла и резервных копий.

Команда `patronictl remove` удаляет состояние всего кластера из DCS: используйте только в запланированной процедуре восстановления. Диагностика и восстановление — в статье [Диагностика Patroni и etcd](patroni_cluster_fix.md).

## pgAdmin (по желанию)

```bash
sudo apt install -y wget gnupg curl apt-transport-https
curl -fsS https://www.pgadmin.org/static/packages_pgadmin_org.pub | sudo gpg --dearmor -o /usr/share/keyrings/packages-pgadmin-org.gpg
echo "deb [signed-by=/usr/share/keyrings/packages-pgadmin-org.gpg] https://ftp.postgresql.org/pub/pgadmin/pgadmin4/apt/$(lsb_release -cs) pgadmin4 main" | sudo tee /etc/apt/sources.list.d/pgadmin4.list
sudo apt update && sudo apt install -y pgadmin4-web
sudo /usr/pgadmin4/bin/setup-web.sh
```

Интерфейс доступен по `http://<адрес>/pgadmin4`. Порты 80 и 81 направляются на веб-серверы узлов PostgreSQL только при наличии на них настроенного pgAdmin. Для одной отдельной установки pgAdmin эти backends потребуется настроить отдельно.

## Типичные проблемы

| Симптом | Причина и действие |
| --- | --- |
| `patronictl list` показывает только одного участника | второй узел не видит etcd: проверьте `etcdctl member list`, DNS и порты 2379/2380 |
| Оба узла стали репликами (нет Leader) | проверьте кворум etcd, состояние Patroni, журналы и доступность узлов; не очищайте DCS без анализа |
| TCP `connection refused` на 5432 через HAProxy | проверьте VIP, прослушивание порта HAProxy и сетевые правила. Если TCP устанавливается, но сеанс сразу закрывается, проверьте наличие доступного backend и состояние `/master` |
| PostgreSQL отвечает `no pg_hba.conf entry` | TCP до PostgreSQL установлен, но правило доступа не найдено: проверьте адрес источника, базу, роль и SSL в `pg_hba.conf` |
| Бывший лидер не возвращается | изучите журналы Patroni и причину невозможности `pg_rewind`; при необходимости переинициализация затрагивает каталог данных реплики и требует проверки состояния кластера и резервной копии |
| VIP не переходит | интерфейс в `keepalived.conf` не совпадает с реальным; не разрешён трафик VRRP (протокол 112) |
| HAProxy не стартует | ошибка в `haproxy -c`, нет файла PEM или нет прав на него |
| PAM «Server unavailable» через HAProxy | сертификат без имени VIP в SAN либо `httpchk` запрашивает путь не вашей версии |

## Источники

- [Patroni: документация](https://patroni.readthedocs.io/)
- [Patroni: переинициализация реплики](https://patroni.readthedocs.io/en/latest/rest_api.html#reinitialize-endpoint)
- [PostgreSQL: ошибки аутентификации](https://www.postgresql.org/docs/14/client-authentication-problems.html)
- [HAProxy: документация](https://docs.haproxy.org/)
- [Keepalived: документация](https://keepalived.readthedocs.io/)
- [etcd: руководство по кластеру](https://etcd.io/docs/latest/op-guide/clustering/)
- [Indeed PAM: отказоустойчивая схема установки](https://docs.indeed-id.ru/privileged-access-manager/3.4/installation-steps/)

