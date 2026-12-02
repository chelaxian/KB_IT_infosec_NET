# Медиахранилище на NFS: подключение и ошибка «Read-only file system»

> **Версия:** Indeed PAM 3.2–3.4, Linux · **Компоненты:** `pam-core` (сервер управления), `gateway-service` (сервер доступа)

## Схема

В интерфейсе PAM нельзя указать NFS-путь вида `nfs-server:/export/share`. Шара монтируется в ОС обоих серверов, пробрасывается в контейнеры как каталог и указывается в `appsettings.json` как локальная файловая система.

```mermaid
flowchart LR
    NFS[("NFS-сервер<br/>nfs-server:/export/share")] -->|"mount"| H["/mnt/pamstorage<br/>(на хосте)"]
    H -->|"bind mount в compose"| C["/mnt/storage<br/>(в контейнере)"]
    C --> S["appsettings.json<br/>Storage → Root: /mnt/storage"]
```

## 1. Монтирование на хосте (оба сервера)

```bash
sudo mkdir -p /mnt/pamstorage

# Debian/Ubuntu
sudo apt install -y nfs-common
# RHEL / Oracle Linux / РЕД ОС
sudo yum install -y nfs-utils

sudo mount -t nfs nfs-server:/export/share /mnt/pamstorage
```

Автомонтирование при загрузке — строка в `/etc/fstab`:

```text
nfs-server:/export/share  /mnt/pamstorage  nfs  defaults  0 0
```

```bash
sudo mount /mnt/pamstorage
mount | grep pamstorage
df -h /mnt/pamstorage
findmnt -T /mnt/pamstorage      # источник, тип nfs и опции (rw)
```

## 2. Проброс в контейнеры

Сервер управления — `/etc/indeed/indeed-pam/docker-compose.management-server.yml`, сервис `core`:

```diff
  core:
    [...]
    volumes:
+     - /mnt/pamstorage:/mnt/storage:rw
```

Сервер доступа — `/etc/indeed/indeed-pam/docker-compose.access-server.yml`, сервис `gateway-service`:

```diff
  gateway-service:
    [...]
    volumes:
+     - /mnt/pamstorage:/mnt/storage:rw
```

## 3. Настройка Storage

Файлы: `/etc/indeed/indeed-pam/core/appsettings.json` и `/etc/indeed/indeed-pam/gateway-service/appsettings.json`.

```json
{
"Storage": {
  "Type": "FileSystem",
  "Settings": {
    "Root": "/mnt/storage"
  }
}
}
```

`Root` — путь **внутри контейнера** (правая часть bind mount), а не путь на хосте.

Если хранилище — SMB-шара (например, Gateway на Windows), используется тип `SMB`:

```json
{
"Storage": {
  "Type": "SMB",
  "Settings": {
    "Root": "\\\\<IP_файлового_сервера>\\IPAMStorage",
    "Domain": "<ДОМЕН>",
    "Login": "<УЗ_для_шары>",
    "Password": "<пароль>"
  }
}
}
```

После правки перезапустите компоненты в запланированное окно:

```bash
cd /etc/indeed/indeed-pam
sudo bash scripts/stop-pam.sh
sudo bash scripts/run-pam.sh
```

## Типичные ошибки

### Симлинк создан поверх существующего каталога

Попытка сделать ссылку `/mnt/storage → /mnt/pamstorage`, когда `/mnt/storage` уже существует как каталог, не создаёт ссылку, а кладёт её внутрь каталога. Проверьте тип объекта:

```bash
ls -ld /mnt/storage
# drwxr-xr-x. 2 root root 4096 ... /mnt/storage              ← обычный каталог
# lrwxrwxrwx. 1 root root   15 ... /mnt/storage -> /mnt/pamstorage   ← симлинк
```

Если это пустой каталог, удалите его и создайте ссылку заново:

```bash
findmnt -T /mnt/storage
# Только если /mnt/storage — пустой каталог, а не точка монтирования:
sudo rmdir /mnt/storage
sudo ln -s /mnt/pamstorage /mnt/storage
```

Для PAM симлинк не обязателен: контейнеру достаточно bind mount `/mnt/pamstorage:/mnt/storage`.

### «Файловая система доступна только для чтения» (Read-only file system)

```text
[root@pamaccess ~]# chmod 777 -R /mnt/storage/
chmod: изменение прав доступа для '/mnt/storage/': Файловая система доступна только для чтения
[root@pamaccess ~]# rm -rf /mnt/storage/
rm: невозможно удалить '/mnt/storage/': Файловая система доступна только для чтения
```

При этом `df -h` показывает NFS смонтированной в `/mnt/pamstorage`, а `/mnt/storage` — просто пустой каталог (в выводе `mount | grep mnt/storage` пусто). Ошибка относится не к NFS, а к **локальной файловой системе**, на которой лежит `/mnt` (обычно `/`), — её ядро переключило в режим `ro`.

```bash
findmnt -T /mnt -o TARGET,SOURCE,FSTYPE,OPTIONS   # ищем опцию ro
mount | grep -E ' on / ' | grep ' ro,'
sudo dmesg | grep -iE 'error|remount|ext4|xfs' | tail -n 30
```

Что делать:

1. Выяснить причину по `dmesg` (ошибки диска, `errors=remount-ro` в `/etc/fstab`).
2. Определить тип файловой системы и порядок восстановления. Для XFS и ext4 применяются разные средства; восстановление корневой ФС выполняют вне её активного использования по процедуре ОС.
3. Только после восстановления `rw` пересоздавать каталог или ссылку. Команда `mount -o remount,rw /mnt/storage` не поможет: `/mnt/storage` не является точкой монтирования («mount point not mounted or bad option»).

> Не лечите ситуацию рекурсивным `chmod 777`: он не решает проблему `ro` и открывает записи сессий всем пользователям.

### SMB/CIFS: монтируется, но запись даёт «Permission denied»

```bash
findmnt -T /mnt/pamstorage -o TARGET,SOURCE,FSTYPE,OPTIONS
sudo -u "<пользователь_контейнера>" sh -c 'f=$(mktemp /mnt/pamstorage/pam-check.XXXXXX) && rm -- "$f"'
```

Проверьте права пользователя, от имени которого шара монтируется (`uid=`, `gid=`, `file_mode=`, `dir_mode=` в опциях `cifs`), и права на самой шаре. Если используется SELinux, проверьте контекст и поддержку меток для конкретной файловой системы. Опция `:z` меняет метки содержимого и требует проверки последствий на общем хранилище.

## Проверка

```bash
docker exec pam-core ls -ld /mnt/storage
docker exec pam-core sh -c 'f=$(mktemp /mnt/storage/pam-check.XXXXXX) && rm -- "$f" && echo OK'
```

После перезагрузки сервера убедитесь, что `mount | grep pamstorage` снова показывает шару до запуска контейнеров, затем запишите и воспроизведите тестовую сессию.

## Источники

- [Indeed PAM 3.2: NFS-хранилище](https://docs.indeed-id.ru/privileged-access-manager/3.2/preparation-for-installation/media-storage/nfs/)
- [Docker: bind mounts](https://docs.docker.com/engine/storage/bind-mounts/)
