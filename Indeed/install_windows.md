# Установка PAM на Windows: подготовка серверов и ошибка запуска PowerShell-сценария

Подготовка Windows-серверов для компонентов PAM (сервер управления на IIS, сервер доступа на роли RDS) и разбор типичной ошибки запуска установочного сценария.

## Подготовка Windows-сервера

```mermaid
flowchart LR
    A[Домен, DNS, время] --> B[Роли IIS / RDS]
    B --> C[Сертификаты]
    C --> D[Доступ к БД и каталогу]
    D --> E[Установка компонентов]
    E --> F[Проверка конфигов и портов]
```

| Шаг | Что сделать |
| --- | --- |
| Домен | ввести серверы в домен, настроить DNS и синхронизацию времени |
| Роли | сервер управления: IIS и ASP.NET; сервер доступа: роль RDS (RemoteApp) |
| Сертификаты | серверный сертификат с FQDN в SAN, корневой и промежуточный CA в доверенных |
| База данных | MS SQL или PostgreSQL, учётная запись `IPAMSQLServiceOps` |
| Секреты | сгенерировать секрет и хеш приложений, ключ SSH Proxy утилитой ConsoleApp |

Генерация секретов и ключа SSH Proxy (каталог `Indeed.PAM\Misc\ConsoleApp`):

```powershell
cd .\Indeed.PAM\Misc\ConsoleApp
.\Pam.ConsoleApp.exe generate-secret
.\Pam.ConsoleApp.exe generate-host-key --size 4096
```

Сохраните значения секрета, его хеша и ключа в защищённом хранилище: они понадобятся в конфигах Core, IdP, Gateway и SSH Proxy (см. [Файлы конфигурации](config_files_locations.md)).

## Подготовка RDS для сервера доступа

В рассматриваемой конфигурации PAM 3.4 сервер доступа RDS развёртывается на Windows Server в домене. В **Диспетчере серверов → Добавить роли и компоненты** выберите установку служб удалённых рабочих столов, стандартное развёртывание и рабочие столы на основе сеансов. В этой конфигурации роли **RD Connection Broker**, **RD Web Access** и **RD Session Host** размещены на одном сервере. Установка может потребовать перезагрузки.

После установки откройте раздел **Службы удалённых рабочих столов** и проверьте состояние развёртывания. Для Gateway Service в рассматриваемой конфигурации используется входящий `5443/TCP`; разрешите его только от нужных источников и сверьте порт со схемой и конфигурацией конкретной установки.

```powershell
Get-WindowsFeature RDS-Connection-Broker,RDS-Web-Access,RDS-RD-Server
Get-RDSessionCollection -ConnectionBroker 'rds.example.com'
Test-NetConnection -ComputerName 'rds.example.com' -Port 5443
```

Проверка TCP показывает доступность порта, но не подтверждает работоспособность аутентификации или RemoteApp. Сертификаты RDS и Gateway настраиваются отдельно: [замена сертификатов](certificates_replace_linux_windows.md). Источники: [подготовка серверов PAM 3.4](https://docs.indeed-id.ru/privileged-access-manager/3.4/preparation-for-installation/servers/) и [настройка RDS](https://edu.indeed-id.ru/mod/lesson/view.php?id=448).

## Проверки перед установкой

```powershell
# доступность HAProxy / сервера управления / БД
tnc -ComputerName <pam-core> -Port 443
tnc -ComputerName <db-host>  -Port 5432      # или 1433 для MS SQL

# проверка цепочки сертификата
certutil -verify -urlfetch C:\temp\<ca>.cer

# тестовый сертификат для проверки (только для лаборатории)
New-SelfSignedCertificate -DnsName "pam-acsrv1.example.com" -CertStoreLocation cert:\LocalMachine\My
```

Проверка подключения к MS SQL через UDL-файл: создайте `sqltest.udl` и откройте его двойным щелчком, либо проверьте строку подключения:

```text
Provider=SQLOLEDB.1;Persist Security Info=False;User ID=IPAMSQLServiceOps;Data Source=<PAM-MGMT1>\SQLEXPRESS
```

## Ошибка запуска PowerShell-сценария

Ошибка запуска установочного сценария не обязательно связана с Execution Policy. Сначала сохраните точный текст ошибки и журнал установки без секретов, проверьте происхождение и целостность сценария.

### Диагностика

```powershell
# политики во всех областях (MachinePolicy / UserPolicy из GPO приоритетнее)
Get-ExecutionPolicy -List

# подпись сценария
Get-AuthenticodeSignature .\<script>.ps1 | Format-List Status,SignerCertificate

# отметка «загружен из интернета» (Zone.Identifier)
Get-Item .\<script>.ps1 -Stream Zone.Identifier -ErrorAction SilentlyContinue

# контроль приложений
Get-AppLockerPolicy -Effective | Select-Object -ExpandProperty RuleCollections | Select-Object -First 5
```

Ориентиры:

| Сообщение | Причина | Решение |
| --- | --- | --- |
| `файл не может быть загружен, так как выполнение сценариев отключено` | политика `Restricted` / `AllSigned` | выбрать допустимый способ запуска (см. ниже) |
| `...is not digitally signed` | политика требует подписи, сценарий не подписан | использовать подписанную поставку Indeed |
| то же, при `RemoteSigned` | файл помечен как скачанный | снять блокировку после проверки происхождения: `Unblock-File` |
| `Set-ExecutionPolicy: ... переопределяется политикой` | значение задано через GPO | согласовать изменение GPO; локально не обойти |
| блокировка без сообщения политики | AppLocker / WDAC | согласовать правило с администратором ИБ |

### Допустимые способы запуска

Если файл получен из доверенного источника и проверен, снимите блокировку и запустите в сеансе с ограниченной областью действия политики:

```powershell
Unblock-File .\<script>.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\<script>.ps1 <параметры>
```

Значение `Bypass` действует только для этого процесса и не меняет общесистемную политику. Если политика задана GPO, параметр `-ExecutionPolicy` может быть проигнорирован: используйте вариант с согласованием правил. Не меняйте политику уровня `LocalMachine` без необходимости и не восстанавливайте её произвольным значением.

После запуска проверьте журналы и состояние компонентов:

```powershell
Get-Service | Where-Object Name -match 'Pam|Indeed'
Get-EventLog -LogName Application -Newest 30 -EntryType Error
```

> В документации Indeed PAM 3.5 основная схема для Windows запускает мастер командой `sudo bash run-wizard.sh` на подготовленном Linux-хосте; файл `indeed-pam-wizard.ps1` есть не во всех версиях и схемах. См. [Мастер конфигурации](wizard.md).

## Источники

- [Microsoft: about_Execution_Policies](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies?view=powershell-5.1)
- [Indeed PAM 3.5: основная схема на Windows](https://docs.indeed-id.ru/privileged-access-manager/3.5/installation/basic-windows/)

