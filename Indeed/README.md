# Indeed Privileged Access Manager: база знаний

Здесь собраны заметки по установке, эксплуатации и диагностике Indeed PAM. Версии и границы проверок указаны в самих статьях: перед изменением рабочей системы сверяйте команды с документацией установленного выпуска и схемой развёртывания.

## С чего начать

- [Установка и подготовка Linux](install_on_linux_ru.md) — заметки и примеры развёртывания ([English version](install_on_linux.md)); части зависят от конкретной версии и окружения.
- [Astra Linux: пакеты и Docker Compose](install_on_astra.md) — заметки по подготовке стенда.
- [Установка на Windows: диагностика запуска сценариев](install_windows.md).
- [Мастер конфигурации](wizard.md) и [обновление 2.10 → 3.0](Обновление_2.10-3.0.pdf) — материалы привязаны к соответствующим версиям.

## Поиск и устранение проблем

| Симптом или задача | Материал |
| --- | --- |
| Ошибки развёртывания, LDAPS, LogServer и Windows | [Сборник ошибок Indeed PAM](errors_indeed_pam.md) |
| Мастер останавливается на сертификатах, `CA check: False` | [Проверка цепочки CA при установке PAM 3.2](certificates_installation_ca_check.md) |
| ConsoleApp не находит существующий ресурс | [Регистр имени ресурса в ConsoleApp](consoleapp_resource_case.md) |
| Компоненты недоступны при пересечении адресов | [Подсети Docker и корпоративная сеть](docker_network_overlap.md) |
| Проверка пароля SSH не завершается из-за приглашения | [Язык приглашения в SSH-шаблоне](ssh_service_template_prompt.md) |
| SSH Proxy не доверяет серверу управления | [Цепочка CA на сервере доступа](ssh_proxy_gateway_ca.md) |
| PamSU, OpenSSL, доверенные CA и контекст SSH | [Диагностика PamSU 3.4](pamsu_openssl_trust.md) |
| Нет доступа к БД, отсутствует `uuid-ossp` | [PostgreSQL: подключение и расширения](pam3.3_fix_error_pgsql.md) |
| Нет лидера Patroni или нарушена репликация | [Диагностика PostgreSQL HA и etcd](patroni_cluster_fix.md) |
| NFS/SMB смонтировано, но запись недоступна | [Диагностика медиахранилища](media_storage_diagnostics.md) |
| Конфликт пакетов Docker на РЕД ОС 8 | [Заметки по Docker на РЕД ОС](fix_RedoOS8_docker.md) |
| Нужен тестовый сертификат для RDS | [Тестовый CA и сертификат RDS](wild_rds_cert_gen.md) |

## Официальные источники

- Документация Indeed PAM: [2.10](https://docs.indeed-id.ru/privileged-access-manager/2.10/intro/) · [3.2](https://docs.indeed-id.ru/privileged-access-manager/3.2/intro/) · [3.4](https://docs.indeed-id.ru/privileged-access-manager/3.4/intro/) · [3.5](https://docs.indeed-id.ru/privileged-access-manager/3.5/intro/).
- [Обучающий портал Indeed](https://edu.indeed-id.ru/) и [база знаний поддержки](https://support.indeed-id.ru/).
