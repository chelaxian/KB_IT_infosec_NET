# Indeed Privileged Access Manager: база знаний

Здесь собраны заметки по установке, эксплуатации и диагностике Indeed PAM. Версии и границы проверок указаны в самих статьях: перед изменением рабочей системы сверяйте команды с документацией установленного выпуска и схемой развёртывания.

## С чего начать

- [Установка и подготовка Linux](install_on_linux_ru.md) — заметки и примеры развёртывания ([English version](install_on_linux.md)); части зависят от конкретной версии и окружения.
- [Astra Linux: пакеты и Docker Compose](install_on_astra.md) — заметки по подготовке стенда.
- [Установка на Windows: подготовка серверов и запуск сценариев](install_windows.md).
- [Первый запуск: домен, ресурсы и проверка доступа](first_launch_and_domain.md).
- [Мастер конфигурации](wizard.md) и [обновление 2.10 → 3.0](Обновление_2.10-3.0.pdf) — материалы привязаны к соответствующим версиям.

## Поиск и устранение проблем

| Симптом или задача | Материал |
| --- | --- |
| `Padding is invalid` при расшифровке данных БД | [Восстановление ключа инсталляции](padding_invalid_database_key.md) |
| Ошибки развёртывания, LDAPS, LogServer и Windows | [Сборник ошибок Indeed PAM](errors_indeed_pam.md) |
| Мастер останавливается на сертификатах, `CA check: False` | [Проверка цепочки CA при установке PAM 3.2](certificates_installation_ca_check.md) |
| ConsoleApp не находит существующий ресурс | [Регистр имени ресурса в ConsoleApp](consoleapp_resource_case.md) |
| Компоненты недоступны при пересечении адресов | [Подсети Docker и корпоративная сеть](docker_network_overlap.md) |
| Проверка пароля SSH не завершается из-за приглашения | [Язык приглашения в SSH-шаблоне](ssh_service_template_prompt.md) |
| Не установлен или изменился отпечаток SSH-сервера, массовое добавление | [Отпечатки SSH-ключей ресурсов](ssh_host_key_fingerprints.md) |
| SSH Proxy не доверяет серверу управления | [Цепочка CA на сервере доступа](ssh_proxy_gateway_ca.md) |
| PamSU, OpenSSL, доверенные CA и контекст SSH | [Диагностика PamSU 3.4](pamsu_openssl_trust.md) |
| Замена сертификатов управления, доступа, балансировщика и RDS | [Замена сертификатов на Linux и Windows](certificates_replace_linux_windows.md) |
| Мастер не принимает корпоративные сертификаты, перезаписывает `ca.crt` | [Автогенерация и замена сертификатов](certificates_wizard_autogen_replace.md) |
| Нужно изменить конфигурацию или состав серверов PAM | [Изменение конфигурации через мастер](wizard_configuration_change.md) |
| Подготовка Microsoft SQL Server для баз PAM, TLS и права | [Microsoft SQL Server для PAM](mssql_pam_database_tls.md) |
| SQL Proxy: `SSPI is not supported`, `EOF` в sqlcmd | [Диагностика MSSQL через sqlcmd](sql_proxy_sqlcmd_diagnostics.md) |
| PostgreSQL Proxy: psql, причина подключения, TLS и политика сессии | [Подключение через PostgreSQL Proxy](postgresql_proxy_session.md) |
| Мастер не подключается к целевому серверу по SSH, логи пустые | [Журналы мастера и TRACE](wizard_ssh_trace_logs.md) |
| Тестовые лицензии истекли, нужно загрузить продуктовые | [Замена тестовых лицензий](license_trial_to_production.md) |
| Планирую пилот: сколько ВМ, какие УЗ, сертификаты и протоколы | [Состав пилота и подготовка](pilot_sizing_prerequisites.md) |
| Где лежат конфиги PAM, WinRM-ошибка поиска УЗ, SMB-хранилище | [Файлы конфигурации и ключевые параметры](config_files_locations.md) |
| Нет доступа к БД, отсутствует `uuid-ossp` | [PostgreSQL: подключение и расширения](pam3.3_fix_error_pgsql.md) |
| Установка обрывается на 90%, `Connection refused` к PostgreSQL | [PostgreSQL: listen_addresses, pg_hba, DNS](postgresql_connection_refused_install.md) |
| LDAP работает, LDAPS нет; два контроллера и SAN | [LDAPS и доверие к CA контроллера домена](ldaps_domain_controller_ca.md) |
| PAM перестал пускать пользователей, сменился пароль служебной УЗ | [Ротация пароля служебной УЗ](service_account_rotation_lockout.md) |
| Сервисные подключения Windows, SSH, PostgreSQL и MSSQL | [Настройка и диагностика сервисных подключений](service_connection_diagnostics.md) |
| Linux вне домена: УЗ `ipam`/`ipam_user`, sudo, порты | [Учётные записи и сетевые доступы Linux](linux_accounts_and_network_matrix.md) |
| RDP из Remmina не подключается | [Remmina и параметр `session bpp`](rdp_remmina_session_bpp.md) |
| Строю отказоустойчивую схему: HAProxy, Keepalived, etcd, Patroni | [Отказоустойчивость PAM](ha_haproxy_patroni_etcd.md) |
| Защита PostgreSQL: TLS, роли и доступ | [Защита PostgreSQL для PAM](postgresql_security.md) |
| Ограничение запуска процессов и доступа к файлам на RDS | [Защита процессов и файлов PAM Gateway](gateway_process_file_protection.md) |
| Нет лидера Patroni или нарушена репликация | [Диагностика Patroni и etcd](patroni_cluster_fix.md) |
| NFS/SMB смонтировано, но запись недоступна | [Диагностика медиахранилища](media_storage_diagnostics.md) |
| Конфликт пакетов Docker на РЕД ОС 8 | [Заметки по Docker на РЕД ОС](fix_RedoOS8_docker.md) |
| Нужен тестовый сертификат для RDS | [Тестовый CA и сертификат RDS](wild_rds_cert_gen.md) |

## Официальные источники

- Документация Indeed PAM: [2.10](https://docs.indeed-id.ru/privileged-access-manager/2.10/intro/) · [3.2](https://docs.indeed-id.ru/privileged-access-manager/3.2/intro/) · [3.4](https://docs.indeed-id.ru/privileged-access-manager/3.4/intro/) · [3.5](https://docs.indeed-id.ru/privileged-access-manager/3.5/intro/).
- [Обучающий портал Indeed](https://edu.indeed-id.ru/) и [база знаний поддержки](https://support.indeed-id.ru/).
