# Мастер не принимает сертификаты: установка с автогенерацией и последующей заменой

Мастер установки сообщает, что сертификат УЦ не прошёл проверку, хотя `openssl verify` вручную проходит успешно. Файл `ca.crt` в рабочем каталоге при этом снова становится самоподписанным.

```mermaid
flowchart LR
    A[Мастер: CA check не пройден] --> B[auto_gen: true]
    B --> C[Установка на самоподписанных сертификатах]
    C --> D[Замена на корпоративные файлы]
    D --> E[chown 23041:23041]
    E --> F[Перезапуск PAM]
```

## Симптомы

- мастер останавливается на странице сертификатов, ручная проверка `openssl verify` успешна;
- после ручной подмены файлов в `workdir/target` мастер снова генерирует самоподписанные;
- `chattr +i` на файле УЦ приводит к тому, что мастер падает на шаге перезаписи.

Проблема воспроизводилась на версиях 3.3 и 3.4 с корпоративными сертификатами, у которых корневой УЦ использует ключ ECC и небольшую длину ключа.

## Шаг 1. Включить автогенерацию

```bash
cd <каталог_дистрибутива>/script/ansible
grep -n auto_gen vars.yaml
```

```diff
- auto_gen: false
+ auto_gen: true
```

Страница сертификатов в мастере всё равно отображается и содержит обязательные поля. Заполните их и продолжайте: при `auto_gen: true` ошибки проверки пропускаются, сертификаты формируются самоподписанные. Запустите установку повторно.

## Шаг 2. Заменить сертификаты после установки

| Сервер | Что положить | Путь |
| --- | --- | --- |
| Управления | цепочка CA (sub CA + root CA) | `/etc/indeed/indeed-pam/ca-certificates/ca.crt` |
| Управления | сертификат и ключ хоста (`.crt`, `.key`) | `/etc/indeed/indeed-pam/certs/` |
| Доступа | сертификат и ключ хоста | `/etc/indeed/indeed-pam/certs/` |
| Доступа | сертификат и ключ для RDP-прокси | `/etc/indeed/indeed-pam/keys/rdp-proxy/` |

Имена файлов хоста оставьте такими же, как в каталоге после установки.

```bash
cat subca.crt rootca.crt > ca-chain.crt
openssl verify -CAfile ca-chain.crt pam.crt

sudo install -m 0644 ca-chain.crt /etc/indeed/indeed-pam/ca-certificates/ca.crt

chown -R 23041:23041 /etc/indeed/indeed-pam/ca-certificates/
chown -R 23041:23041 /etc/indeed/indeed-pam/certs/
chown -R 23041:23041 /etc/indeed/indeed-pam/keys/rdp-proxy/   # на сервере доступа
```

Перезапустите PAM из рабочего каталога `/etc/indeed/indeed-pam`: запуск скриптов из другого каталога в ранних версиях нарушал работу.

```bash
cd /etc/indeed/indeed-pam
bash scripts/stop-pam.sh
bash scripts/set-permissions.sh
bash scripts/run-pam.sh
```

## Проверка

```bash
sudo docker exec -it pam-core curl https://<core-fqdn>/idp/health
```

Ответ `"Status":"Healthy"` для IdP и его БД показывает состояние этой проверки. Дополнительно проверьте вход в консоли и работу остальных компонентов с новыми сертификатами.

## Если после замены открывается пустая страница

Проверьте журналы компонентов и цепочки сертификатов, затем сверьте алгоритм и параметры сертификатов с [требованиями Indeed](https://docs.indeed-id.ru/privileged-access-manager/3.4/preparation-for-installation/certificates/). Исправность `/idp/health` сама по себе не подтверждает работоспособность веб-интерфейса.

