# Мастер конфигурации Indeed PAM

Мастер (Indeed Wizard) устанавливает PAM, обновляет версию и меняет конфигурацию. Он запускается в Docker-контейнере на подготовленном Linux-хосте и по SSH разворачивает компоненты на целевые серверы. Порядок шагов зависит от версии и схемы развёртывания, поэтому сверяйтесь с документацией своего выпуска.

## Как работает мастер

```mermaid
sequenceDiagram
    participant A as Администратор
    participant W as Контейнер мастера<br/>(pam-web-wizard-api)
    participant T as Целевые серверы
    A->>W: run-wizard.sh (код авторизации и ссылка в консоли)
    A->>W: веб-интерфейс: схема, серверы, сертификаты, БД, учётные записи
    W->>T: SSH + sudo: run-deploy.sh
    T-->>W: журнал развёртывания
    W-->>A: результат, файл состояния
```

Состояние мастера хранится в каталоге `state/` рядом с дистрибутивом (в том числе `docker-compose.web-wizard.yml` и `web-wizard/config.prod.json`). Сохраняйте этот каталог в защищённом месте: он нужен при обновлении и содержит параметры установки.

## Запуск

```bash
cd ~/IndeedPAM_<версия>/indeed-pam-linux
sudo bash run-wizard.sh          # обычный запуск
sudo bash run-wizard.sh -vvv     # подробный вывод
```

В консоли отображаются код авторизации и ссылка на веб-интерфейс мастера. Если после этого вывод прекращается, а страница не открывается, проверьте контейнеры и порты:

```bash
sudo docker ps --format '{{.Names}}\t{{.Status}}' | grep -i wizard
sudo docker logs pam-web-wizard-api --tail 100
```

## Что подготовить

| Тема | Что проверить | Статья |
| --- | --- | --- |
| Серверы | число и роли ВМ, ОС, ресурсы | [Состав пилота и подготовка](pilot_sizing_prerequisites.md) |
| Доступ по SSH | учётная запись с `sudo`, порт 22, доверие по ключу или паролю | [Мастер не подключается по SSH](wizard_ssh_trace_logs.md) |
| Сертификаты | корневой и промежуточный CA, серверные сертификаты с SAN | [Проверка цепочки CA](certificates_installation_ca_check.md) |
| База данных | поддерживаемая версия СУБД и необходимые расширения для выбранной версии PAM | [PostgreSQL и расширения](pam3.3_fix_error_pgsql.md) |
| Сеть Docker | подсети не пересекаются с корпоративными | [Подсети Docker](docker_network_overlap.md) |
| Каталог | учётные записи и LDAPS | [LDAPS и CA контроллера](ldaps_domain_controller_ca.md) |
| Медиахранилище | NFS / SMB, права записи | [Диагностика медиахранилища](media_storage_diagnostics.md) |
| Высокая доступность | HAProxy, Patroni, etcd | [Отказоустойчивая схема](ha_haproxy_patroni_etcd.md) |

## Журналы мастера

```text
indeed-pam/logs/wizard.log
indeed-pam/logs/wizard-full.log
```

При проблемах поднимите уровень журналирования мастера до `TRACE` и повторите шаг; смотрите журналы **мастера**, а не развёртывания.

## Типичные проблемы

| Симптом | Куда смотреть |
| --- | --- |
| мастер падает на 40–90% на шаге сертификатов | [Автогенерация и замена сертификатов](certificates_wizard_autogen_replace.md) |
| мастер не подключается к целевому серверу | [Журналы мастера и ручной запуск](wizard_ssh_trace_logs.md) |
| этап `Start PAM and healthcheck` завершился ошибкой | [Сборник ошибок](errors_indeed_pam.md) |
| ошибка загрузки лицензий | [Замена тестовых лицензий](license_trial_to_production.md) |
| `Connection refused` к PostgreSQL | [PostgreSQL: listen_addresses, pg_hba, DNS](postgresql_connection_refused_install.md) |

## Документация

- [Indeed PAM 3.4: порядок установки](https://docs.indeed-id.ru/privileged-access-manager/3.4/installation-steps/)
- [Indeed PAM 3.4: подготовка к установке](https://docs.indeed-id.ru/privileged-access-manager/3.4/preparation-for-installation/)
- [Indeed PAM 3.4: отказоустойчивая схема на Windows](https://docs.indeed-id.ru/privileged-access-manager/3.4/installation/fault-tolerant-windows/)
- [Indeed PAM 3.5: основная схема на Windows](https://docs.indeed-id.ru/privileged-access-manager/3.5/installation/basic-windows/)

