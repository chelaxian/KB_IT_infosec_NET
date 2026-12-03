# РЕД ОС 8: конфликт пакетов Docker и запуск мастера PAM

Конфликт версий Docker, `containerd` или `runc` может прервать установку контейнерного стека. Эта инструкция помогает определить источник конфликта и проверить среду до запуска мастера Indeed PAM.

## Симптомы и направление проверки

| Симптом | Что проверить |
| --- | --- |
| DNF сообщает о несовместимых зависимостях | версии и репозитории пакетов Docker, `containerd` и `runc` |
| `docker compose` не найден | наличие CLI-плагина и его версию |
| Мастер сообщает `Operation not permitted`, владелец `nobody` | UID/GID каталогов, монтирования, параметры Docker и SELinux |
| Docker не запускается | конфигурацию демона и журнал службы |

## 1. Соберите сведения о пакетах

```bash
cat /etc/os-release
rpm -qa | grep -Ei 'docker|containerd|runc|moby' | sort
sudo dnf repolist --enabled
sudo dnf list --showduplicates docker-ce docker-ce-cli containerd.io runc
docker version
docker compose version
```

Сохраните полный текст ошибки DNF: он показывает конкретные пакеты и ограничения версий. Сверьте поддерживаемую ОС, Docker и Compose с документацией **своей версии PAM** и поставщика ОС. Не предполагается, что определённая версия Docker CE подходит каждому выпуску.

## 2. Проверьте репозитории и зависимости

```bash
sudo dnf repoinfo
sudo dnf repoquery --installed --requires docker-ce
sudo dnf check
```

В одном случае пакеты из репозиториев ОС конфликтовали с пакетами другого источника. Пример исключения в нужной секции `.repo`:

```ini
exclude=docker* containerd* runc*
```

Это исключение влияет на обновления пакетов. Применяйте его только после определения конфликтующего репозитория и проверки поддерживаемого источника пакетов. Не переносите пример на все серверы автоматически. Перед изменением файла сохраните копию и проверьте список доступных обновлений.

Замена или удаление пакетов Docker и `containerd` влияет на все контейнерные сервисы хоста. До транзакции изучите список изменений DNF и сохраните конфигурацию и данные. Каталоги `/var/lib/docker`, `/var/lib/containerd` и `/etc/docker` не являются временными файлами.

### Пример разрешения конфликта пакетов

В исходном случае конфликтовали пакеты из репозиториев РЕД ОС `Base` и `Updates` с пакетами Docker CE. В соответствующие секции обоих `.repo` добавляли `exclude=docker* containerd* runc*`, затем проверяли исключения:

```bash
sudo grep -n -E '^\[|^exclude=' /etc/yum.repos.d/RedOS-Base.repo /etc/yum.repos.d/RedOS-Updates.repo
sudo dnf list --showduplicates docker-ce docker-ce-cli containerd.io runc
```

После проверки источников в том окружении устанавливали Docker CE и Compose из репозитория Docker:

```bash
sudo dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
sudo dnf install docker-ce docker-ce-cli docker-compose-plugin containerd.io --nobest
sudo systemctl enable --now docker
sudo docker version
sudo docker compose version
```

`--nobest` разрешает выбрать не самую новую версию пакета. Перед подтверждением транзакции проверьте список устанавливаемых и удаляемых пакетов и совместимость с вашим выпуском PAM и РЕД ОС. Исключения из репозиториев и подключение стороннего источника меняют порядок обновлений.

## 3. Проверьте демон и права

```bash
sudo systemctl status docker --no-pager
sudo journalctl -u docker -b --no-pager | tail -100
sudo docker info
sudo cat /etc/docker/daemon.json
sudo ls -ldn <каталог_дистрибутива> <каталог_состояния>
findmnt -T <каталог_состояния>
```

Если файла `daemon.json` нет, проверьте параметры службы через `systemctl cat docker`. Особое внимание уделите `userns-remap`, rootless-режиму, владельцам каталогов и ограничениям SELinux. UID `65534` сам по себе не доказывает конкретную причину. Изменение `userns-remap` влияет на доступ к существующим объектам Docker: согласуйте его для своей схемы и сохраняйте остальные настройки демона. Не удаляйте `daemon.json` целиком.

```bash
getenforce
sudo journalctl -k -b --no-pager | grep -i 'avc:.*denied' | tail -30
```

## 4. Проверка после исправления

```bash
sudo systemctl is-active docker
docker version
docker compose version
sudo docker ps -a
```

После проверки запустите мастер из каталога дистрибутива своей версии и используйте адрес из вывода сценария:

```bash
cd <каталог_дистрибутива>/indeed-pam
sudo bash run-wizard.sh -vvv
```

При ошибке подключения к целевому серверу смотрите [журналы мастера](wizard_ssh_trace_logs.md). Для подготовки Astra Linux есть [отдельная статья](install_on_astra.md).

## Источники

- [Требования к серверным компонентам Indeed PAM 3.5](https://docs.indeed-id.ru/privileged-access-manager/3.5/system-requirements/server-components/)
- [Docker: user namespace remapping](https://docs.docker.com/engine/security/userns-remap/)
- [Docker: конфигурация демона](https://docs.docker.com/engine/daemon/)
