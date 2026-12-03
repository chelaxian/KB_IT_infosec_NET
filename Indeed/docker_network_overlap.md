# Пересечение подсетей Docker с корпоративной сетью

> **Версия:** Indeed PAM 3.4, Linux, Docker Compose · **Затронутые компоненты:** `pam-nginx`, `pam-core`, `pam-idp`, `pam-ls`, `pam-mc`, `pam-uc`

## Симптом

После перезагрузки сервера управления (в примере — после установки антивирусного агента) веб-интерфейс PAM перестал открываться: браузер долго ждёт ответа и завершает запрос ошибкой, форма аутентификации не появляется. При этом все контейнеры запущены и имеют статус `healthy`:

```text
root@pam-core:~# docker ps
CONTAINER ID   IMAGE                                   STATUS                   NAMES
1ad97e299164   .../indeed-pam-nginx:3.4.0-master...    Up 6 seconds (healthy)   pam-nginx
575323b7044e   .../indeed-log-server:9.9.0             Up 6 seconds (healthy)   pam-ls
d29d5a1f0714   .../indeed-pam-core:3.4.0-master...     Up 6 seconds (healthy)   pam-core
70b6fdf0f001   .../indeed-pam-idp:3.4.0-master...      Up 6 seconds (healthy)   pam-idp
e038b08697ae   .../indeed-pam-uc:3.4.0-master...       Up 6 seconds (healthy)   pam-uc
fec3f7bc80a4   .../indeed-pam-mc:3.4.0-master...       Up 6 seconds (healthy)   pam-mc
```

Исключение файлов PAM в антивирусе и полное удаление агента не помогли — причина оказалась в сети.

## Причина

В описанной схеме Compose создаёт несколько bridge-сетей (`pam-core-network`, `pam-idp-network`, `pam-ls-network` и т. д.) и выделяет подсети из настроенных пулов Docker. Состав пулов зависит от версии и настроек демона. Если контроллеры домена или другие зависимости PAM находятся в такой же подсети, трафик к ним уходит не в корпоративную сеть, а в соседний контейнерный bridge. Тогда `pam-core` и `pam-idp` не могут обратиться к каталогу, а интерфейс «висит» на ожидании ответа.

```mermaid
flowchart LR
    C["pam-core<br/>eth1: 172.18.0.4"] -->|"запрос к 172.18.7.21"| B["docker bridge<br/>pam-ls-network 172.18.0.0/16"]
    B -.->|"адрес считается локальным,<br/>ответа нет"| X(("тупик"))
    C -.->|"ожидаемый путь через шлюз"| DC[("Контроллер домена<br/>172.18.7.0/24")]
```

## Диагностика

**1. Адреса контейнеров по сетям**

```bash
docker ps -q | xargs -I {} docker inspect -f \
  '{{.Name}}{{range $k,$v := .NetworkSettings.Networks}} /{{$k}}: {{$v.IPAddress}}{{end}}' {}
```

```text
/pam-nginx /pam-core-network: 172.16.221.2 /pam-idp-network: 172.21.0.2 /pam-ls-network: 172.18.0.2 /pam-mc-network: 172.19.0.3 /pam-uc-network: 172.20.0.2
/pam-idp   /pam-idp-network: 172.21.0.3
/pam-core  /pam-core-network: 172.16.221.3 /pam-ls-network: 172.18.0.4
/pam-uc    /pam-uc-network: 172.20.0.3
/pam-mc    /pam-mc-network: 172.19.0.2
/pam-ls    /pam-ls-network: 172.18.0.3
```

Здесь сеть `pam-ls-network` занимает `172.18.0.0/16`, а контроллеры домена имеют адреса `172.18.7.x` — подсети пересекаются.

**2. Маршрут и доступность из сетевого пространства каждого контейнера**

```bash
for c in pam-core pam-nginx pam-ls pam-idp; do
  PID=$(docker inspect -f '{{.State.Pid}}' $c)
  echo "== $c"; nsenter -t $PID -n ip route get 172.18.7.21
  nsenter -t $PID -n ping -c1 -W1 172.18.7.21 >/dev/null && echo OK || echo FAIL
done
```

```text
== pam-core
172.18.7.21 dev eth1 src 172.18.0.4 uid 0      # маршрут ведёт в docker-сеть pam-ls-network
FAIL
== pam-nginx
172.18.7.21 dev eth3 src 172.18.0.2 uid 0
FAIL
== pam-ls
172.18.7.21 dev eth0 src 172.18.0.3 uid 0
FAIL
== pam-idp
172.18.7.21 via 172.21.0.1 dev eth0 src 172.21.0.3 uid 0
FAIL
```

Признак проблемы: маршрут к контроллеру домена идёт через `dev ethN` с адресом источника из подсети контейнера (`172.18.0.x`), а не через шлюз `172.21.0.1`/корпоративный маршрут, и пинг не проходит. Для сравнения проверьте хост:

```bash
ip route get 172.18.7.21
ip -4 addr show | grep -E 'br-|docker0'
docker network inspect pam-ls-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
```

## Решение

Выберите свободные диапазоны, которых нет в адресном плане (VPN, филиалы, другие Docker-хосты), и задайте подсети сетей сервера управления явно. Файл — `/etc/indeed/indeed-pam/docker-compose.management-server.yml`; адреса замените свободными диапазонами своей сети:

```diff
networks:
  pam-ls-network:
    name: pam-ls-network
    driver: bridge
+    ipam:
+      config:
+        - subnet: 10.250.18.0/24
  pam-idp-network:
    name: pam-idp-network
    driver: bridge
+    ipam:
+      config:
+        - subnet: 10.250.21.0/24
```

Аналогично задайте подсети для остальных сетей (`pam-core-network`, `pam-mc-network`, `pam-uc-network`), если они тоже пересекаются с адресным планом.

Альтернатива для всего хоста — ограничить пул Docker в `/etc/docker/daemon.json` (влияет на автоматический выбор подсетей для новых сетей; существующие сети не переназначаются):

```json
{
  "default-address-pools": [
    { "base": "10.250.0.0/16", "size": 24 }
  ]
}
```

Применение (сети пересоздаются, сервис недоступен на время работ):

```bash
cd /etc/indeed/indeed-pam
sudo bash scripts/stop-pam.sh
# При правке daemon.json перезапуск Docker затрагивает все контейнеры хоста.
docker network ls | grep pam          # старые сети должны быть удалены
docker network inspect pam-ls-network  # проверьте используемые сети до их пересоздания
sudo bash scripts/run-pam.sh
```

## Проверка

Для проверки используйте тот же адрес контроллера, что и при диагностике: в примере это `172.18.7.21`. ICMP может быть заблокирован, поэтому дополнительно проверяйте нужный TCP-порт и TLS.

```bash
docker network inspect pam-ls-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'   # новая подсеть
PID=$(docker inspect -f '{{.State.Pid}}' pam-core)
nsenter -t $PID -n ip route get 172.18.7.21   # маршрут к проверяемому контроллеру
nsenter -t $PID -n ping -c1 -W1 172.18.7.21   # при разрешённом ICMP
```

После этого страница входа открывается, а в `/etc/indeed/indeed-pam/logs/idp/errors.log` нет ошибок подключения к каталогу.

## Профилактика

- Перед установкой сверьте адресный план с `172.16.0.0/12` и `192.168.0.0/16`: сверьте реальные пулы установленного демона с документацией Docker.
- Фиксируйте подсети в compose-файлах, чтобы они не менялись после перезагрузки или добавления новых контейнеров.
- Сравнивайте не только `ping` с хоста, но и маршрут из сетевого пространства контейнера (`nsenter ... ip route get`).

## Источники

- [Indeed: ошибка «LDAP server is unavailable»](https://support.indeed-id.ru/Knowledgebase/Article/View/osibka-pri-vxode-v-sistemu-pam-ldap-server-is-unavailable)
- [Docker: default address pools](https://docs.docker.com/reference/cli/dockerd/#default-network-options)
