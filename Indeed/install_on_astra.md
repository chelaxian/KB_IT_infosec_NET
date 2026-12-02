# Подготовка Astra Linux к установке Indeed PAM

Пакеты и команды для подготовки Astra Linux 1.8 к установке PAM: исправление конфликта Docker Compose, базовые утилиты, клиенты баз данных и окружение для Ansible. Версии пакетов сверяйте с документацией Indeed для своего выпуска и репозиториями Astra Linux.

## Порядок подготовки

```mermaid
flowchart LR
    A[0. Исправить dpkg и compose] --> B[1. Базовые пакеты]
    B --> C[2. Docker Compose v2]
    C --> D[3. Клиенты БД и PAM-модули]
    D --> E[4. Python и Ansible]
    E --> F[5. Проверка]
```

## 0. Конфликт dpkg: старый docker-compose

Симптом: установка `docker-compose-v2` прерывается конфликтом файлов со старым пакетом `docker-compose`.

Сначала проверьте состояние и предложенную транзакцию:

```bash
dpkg --audit
dpkg -l | grep -i compose
apt-cache policy docker-compose docker-compose-v2
sudo apt-get -s --fix-broken install
```

Сверьте имена пакетов с репозиториями своей редакции Astra Linux. После оценки зависимостей устраните конкретный конфликт через пакетный менеджер и проверьте `docker compose version`. Принудительное удаление и `autoremove` затрагивают зависимости и не являются обязательным шагом.

## 1. Базовые пакеты и сетевая диагностика

```bash
sudo apt update && sudo apt install -y \
  curl wget vim nano htop iotop-c net-tools iproute2 iptables-persistent \
  sysstat lsof strace tcpdump dnsutils nmap \
  jq tree unzip zip rsync git \
  openssh-server openssh-client \
  docker.io docker-compose-v2
```

| Группа | Пакеты | Зачем |
| --- | --- | --- |
| Сеть и диагностика | `net-tools`, `iproute2`, `tcpdump`, `dnsutils`, `nmap` | проверка портов, DNS и маршрутов |
| Система | `htop`, `iotop-c`, `sysstat`, `lsof`, `strace` | нагрузка и поиск причин сбоев |
| Утилиты | `jq`, `rsync`, `unzip`, `git` | работа с конфигами и дистрибутивом |
| Контейнеры | `docker.io`, `docker-compose-v2` | запуск компонентов PAM |
| SSH | `openssh-server` | доступ мастера к целевому серверу |

## 2. Docker Compose

Если пакета `docker-compose-v2` нет в репозитории, можно установить standalone-бинарник:

```bash
sudo curl -L "https://github.com/docker/compose/releases/download/v2.29.2/docker-compose-linux-x86_64" \
  -o /usr/local/bin/docker-compose
sudo chmod +x /usr/local/bin/docker-compose
docker-compose version
```

Это отдельная команда `docker-compose` и она не добавляет CLI-плагин `docker compose`. Проверьте архитектуру и целостность бинарника; для поддерживаемой установки предпочтителен пакетный менеджер ОС.

## 3. Клиенты БД и модули PAM

```bash
sudo apt install -y \
  libpam0g-dev libpam-modules \
  postgresql-client mariadb-client redis-tools \
  ldap-utils ldb-tools smbclient \
  apparmor-utils auditd rsyslog \
  apache2-utils \
  socat ncdu testssl.sh
```

Назначение: `postgresql-client` — проверка БД (`psql`), `ldap-utils` — проверка LDAP/LDAPS (`ldapsearch`), `smbclient` — проверка медиахранилища SMB, `testssl.sh` — проверка TLS-настроек. Если на хосте нужна СУБД PostgreSQL, версию выбирайте по требованиям установленного выпуска PAM.

## 4. Python и Ansible

```bash
sudo apt install -y python3-pip python3-venv python3-dev python3-cryptography
python3 -m venv venv
source venv/bin/activate
python -m pip install --upgrade pip ansible yq pyOpenSSL cryptography
ansible --version
deactivate
```

## 5. Проверка

```bash
docker --version
docker compose version
systemctl is-active docker ssh
python3 --version
```

После этого запускайте мастер: [Мастер конфигурации](wizard.md). Для офлайн-развёртывания заранее подготовьте все пакеты и образы.

> `docker system prune -a` удаляет все неиспользуемые образы и другие объекты Docker и не является шагом установки.

## Если не хватает PostgreSQL нужной версии

В основном репозитории Astra может не быть PostgreSQL 12+. Варианты: подключить расширенный репозиторий Astra либо вынести СУБД на другую ВМ или дистрибутив. См. [PostgreSQL: подключение и расширения](pam3.3_fix_error_pgsql.md).

