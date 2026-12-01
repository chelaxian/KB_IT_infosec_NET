**dpkg конфликт docker-compose**. Исправьте + доп. пакеты.
**Исправленные команды для Astra Linux 1.8**

Это набор заметок для отдельной среды, а не подтверждённая универсальная инструкция установки. Версии пакетов и способ установки проверяйте по документации Indeed для нужного выпуска и репозиториям Astra Linux. Принудительное удаление пакетов выполняйте только после диагностики конфликта и оценки зависимостей.
## 0. Fix dpkg (удалить старый compose)
```bash
sudo apt --fix-broken install -y
sudo dpkg --remove --force-remove-reinstreq docker-compose docker-compose-v2
sudo apt autoremove -y
sudo apt install -y docker-compose-v2
docker compose version
```

## 1. Базовые + сеть/диагностика
```bash
sudo apt update && sudo apt install -y \
  curl wget vim nano htop iotop-c net-tools iproute2 iptables-persistent \
  sysstat lsof strace tcpdump dnsutils nmap \
  jq tree unzip zip rsync git \
  openssh-server openssh-client \
  docker.io docker-compose-v2
```

## 2. Docker Compose v2 (если нет)
```bash
sudo curl -L "https://github.com/docker/compose/releases/download/v2.29.2/docker-compose-linux-x86_64" -o /usr/local/bin/docker-compose
sudo chmod +x /usr/local/bin/docker-compose
docker-compose version
```

Это standalone-бинарник `docker-compose`; он не устанавливает CLI-плагин `docker compose`. Архитектуру, происхождение и целостность бинарника необходимо проверить; для поддерживаемой установки предпочтителен пакетный менеджер ОС.

## 3. Базы + PAM
```bash
sudo apt install -y \
  libpam0g-dev libpam-modules \
  postgresql-client mariadb-client redis-tools \
  ldap-utils ldb-tools smbclient \
  apparmor-utils auditd rsyslog \
  apache2-utils \
  socat ncdu testssl.sh 
```

## 4. Python/Ansible (Astra pip)
```bash
sudo apt install -y python3-pip python3-venv python3-dev python3-cryptography
python3 -m venv venv
source venv/bin/activate
python -m pip install --upgrade pip ansible yq pyOpenSSL cryptography
ansible --version
deactivate
```

## 5. Чек + очистка
```bash
docker compose version
```

Проверяйте установку необходимых компонентов отдельно. `docker system prune -a` удаляет неиспользуемые образы и другие объекты Docker и не является обязательным шагом установки. Адрес мастера смотрите в выводе запуска; готовность к офлайн-развёртыванию зависит от наличия всех необходимых пакетов и образов.





