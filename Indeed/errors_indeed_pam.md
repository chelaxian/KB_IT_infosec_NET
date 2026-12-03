# Ошибки Indeed PAM: диагностика установки и эксплуатации

## 📑 Оглавление

- [Ошибки на этапе Start PAM and healthcheck](#ошибки-на-этапе-start-pam-and-healthcheck)
- [Проблемы с LDAPS соединением с доменом](#проблемы-с-ldaps-соединением-с-доменом)
- [LogServer remote server returned an error (500)](#logserver-remote-server-returned-an-error-500)
- [Name or service not known (ls 5080)](#name-or-service-not-known-ls-5080)
- [The supplied credential is invalid](#the-supplied-credential-is-invalid)
- [Исключение при вызове .ctor с 1 аргументами](#исключение-при-вызове-ctor-с-1-аргументами)
- [Отсутствие пути в реестре](#отсутствие-пути-в-реестре)

---

Для ошибки расшифровки данных БД см. [Padding is invalid: восстановление ключа](padding_invalid_database_key.md).

## Ошибки на этапе Start PAM and healthcheck

Ошибка на этапе `90#Start PAM and healthcheck` означает, что запуск или проверка работоспособности завершились ошибкой. Само название этапа не подтверждает успешную установку всех компонентов: проверьте журнал развёртывания и состояние сервисов.

Учебный материал Indeed PAM 3.4 рекомендует начать с открытия `/mc` и проверки остановившихся контейнеров; `pam-ca-certificates` — служебный контейнер, статус `Exited` для него ожидаем. См. [ошибки healthcheck](https://edu.indeed-id.ru/mod/page/view.php?id=472).

### Диагностика

На сервере управления определите контейнер, который завершился или не прошёл healthcheck:

```bash
cd /etc/indeed/indeed-pam
sudo docker ps -a --format 'table {{.Names}}\t{{.Status}}'
sudo docker inspect <имя_контейнера> --format '{{json .State.Health}}'
sudo docker logs --tail 100 <имя_контейнера>
```

Сопоставьте время ошибки с журналом развёртывания мастера. Для кратковременных служебных контейнеров `Exited` может быть нормальным состоянием: проверьте код завершения и назначение контейнера в вашей версии. Если не запускается БД, отдельно проверьте DNS, порт и `pg_hba.conf` — [диагностика PostgreSQL](postgresql_connection_refused_install.md).

---

## Проблемы с LDAPS соединением с доменом

Все проверки выполняются с Linux серверов.

Curl 
Команда для проверки:

```

username - Имя учетной записи для чтения каталога

local.test - Имя домена

curl ldaps://local.test --cacert /etc/indeed/indeed-pam/ca-certificates/ca.crt -u username@local.test

```

Если при выполнении команды, есть ошибки, то попробовать выполнить запрос на конкретный контроллер домена:

```

dc.1.local.test - FQDN имя контроллера домена

curl ldaps://dc.1.local.test --cacert /etc/indeed/indeed-pam/ca-certificates/ca.crt -u username@local.test

```

Если проверка отдельных контроллеров проходит, а общего имени — нет, возможна ошибка соответствия имени сертификату, но также проверьте DNS, доступность каждого возвращаемого контроллера и цепочки сертификатов. Уточните причину по тексту ошибки проверки TLS.

Сверьте SAN сертификата с именем, используемым PAM, и проверьте цепочку каждого контроллера. Проверка по FQDN отдельного контроллера помогает диагностике, но не гарантирует работу импорта и сервисных операций. Подробнее: [диагностика LDAPS](ldaps_domain_controller_ca.md).

LDAPSearch 
Команда для проверки:

```

env LDAPTLS_CACERT=/etc/indeed/indeed-pam/ca-certificates/ca.crt ldapsearch -x -LLL -H ldaps://local.test  -D pamread@local.test  -W  -b "dc=local,dc=test"

```

Openssl
Команда для проверки c сервера управления:

```

local.test - Имя домена

openssl s_client -connect local.test:636 -servername local.test -verify_hostname local.test -verify_return_error -CAfile /etc/indeed/indeed-pam/ca-certificates/ca.crt

```

---

## LogServer remote server returned an error (500)

В логах ошибка следующего содержания:

```

2025-07-02 20:04:50.2903|1|FATAL|Indeed.LogServer.Program|Stopped program because of exception System.Security.Cryptography.CryptographicException: The key {[ключ шифрования]} was not found in the key ring. For more information go to https://aka.ms/aspnet/dataprotectionwarning

```

В консоли администратора:

<img width="286" height="188" alt="image" src="https://github.com/user-attachments/assets/ac81bd53-3657-47a7-a96a-d0c5414acbf2" />

Не удаётся расшифровать только конфигурационный файл LogServer.

Алгоритм решения:

1. Выполнить расшифровку конфигурационных файлов командой:

```

.\Pam.Tools.Configuration.Protector.exe unprotect

```

   Будет ошибка следующего характера:

```

Error: The key {protector_key} was not found in the key ring. For more information go to https://aka.ms/aspnet/dataprotectionwarning

```

2. Заменить зашифрованное значение в конфигурационном файле LogServer, на строку подключения к БД:

   `C:\inetpub\wwwroot\ls\targetConfigs\Pam.DbTarget.config`

   Пример:

```

Server=[FQDNorIPaddressBD];Database=[NameBD];User Id=[Username];Password=[Password];TrustServerCertificate=False

```

   Заполненную строку можно взять из конфигурационных файлов Core или Idp, но заменить наименование БД на используемое для компонента LogServer (по умолчанию в мастере конфигурации значение ILS)

3. Выполнить повторное шифрование конфигурационных файлов:

```

.\Pam.Tools.Configuration.Protector.exe protect

```

4. Перезапустить IIS чтобы изменения вступили в силу.
<img width="378" height="278" alt="image" src="https://github.com/user-attachments/assets/28afee4d-317f-4856-84b2-d4c387456996" />

---

## Name or service not known (ls 5080)

При переходе на вкладку "События" отображается ошибка:

Can not read scheme config from server

	Name or service not known (ls:5080)

		Name or service not known (ls:5080)

			Name or service not known

Проверьте логи компонента LogServer:

- Linux:

  /etc/indeed/indeed-pam/logs/ls/

- Windows:

  C:\inetpub\wwwroot\ls\Logs\

Ошибка:

  Exception data:

    Severity: FATAL

    SqlState: 28000

    MessageText: no pg_hba.conf entry for host "192.0.2.10", user "example_user", database "example_db", no encryption

    File: auth.c

    Line: 540

    Routine: ClientAuthentication

Решение:

Проверьте фактический адрес клиента, пользователя, базу и используемый TLS. Правило `hostssl` не совпадает с подключением `no encryption`. Проверьте конфигурацию и журнал PostgreSQL, затем добавьте адресное правило для нужного пользователя и базы. Подробнее: [подключение PostgreSQL](postgresql_connection_refused_install.md) и [защита PostgreSQL](postgresql_security.md).

---

## The supplied credential is invalid.

В учебном материале PAM 3.2 ошибка связывается с учётной записью чтения каталога. Сверьте UPN и пароль в `UserCatalog` конфигураций IdP и Core; порядок расшифровки, редактирования и повторной защиты зависит от версии. См. [диагностику Indeed](https://edu.indeed-id.ru/mod/page/view.php?id=333).

В логах ошибка:

/etc/indeed/indeed-pam/logs/idp/
C:\inetpub\wwwroot\idp\logs\
```

2025-07-16 16:22:31.7353|65|ERROR|Microsoft.AspNetCore.Diagnostics.ExceptionHandlerMiddleware|An unhandled exception has occurred while executing the request.|Indeed.UserCatalog.Interfaces.UserCatalogException: Failed to get users  

---> System.DirectoryServices.Protocols.LdapException: The supplied credential is invalid.

```

Ошибка указывает на отказ при проверке учётных данных для чтения каталога; проверьте актуальность пароля, блокировку, область действия и применимую конфигурацию каталога. Сетевые и TLS-ошибки диагностируйте отдельно.

PAM сменил пароль управляемой учётной записи, а значение в конфигурации чтения каталога осталось прежним. После исправления конфигурации вход восстановился. Признак «пароль не истекает» в каталоге не исключает его смену политикой PAM. Проверьте назначенные и действующие по умолчанию политики, а также разделение учётных записей для чтения каталога и сервисных операций. Дальнейшую ротацию настройте в соответствии с политикой безопасности организации.

Используйте процедуру изменения конфигурации для установленной версии и схемы PAM, согласовав восстановление с администратором и поддержкой. Перед изменениями подготовьте резервную копию и план восстановления. После применения проверьте вход и журнал на тестовой учётной записи.

[Indeed PAM 3.4: изменение конфигурации](https://docs.indeed-id.ru/privileged-access-manager/3.4/configuration-change/).

---

## Исключение при вызове .ctor с 1 аргументами

Ошибка `Invalid parameter` при развёртывании может возникать при обращении к модулю Remote Desktop. Проверьте, воспроизводится ли она независимо от мастера на сервере RDS:

```powershell
Import-Module RemoteDesktop
Get-RDSessionCollection -ConnectionBroker <fqdn_broker> -ErrorAction Stop
Get-WindowsFeature RDS-Connection-Broker,RDS-RD-Server
Get-Service Tssdis,TermService
```

Сверьте имя брокера, состояние ролей и журналы Windows с параметрами развёртывания. Команда выполняется с правами администратора. Если ошибка повторяется внутри системного модуля Microsoft, сохраните текст исключения и версии Windows и модуля для диагностики с поддержкой. Правка `SessionDesktopCollection.psm1` и изменение владельца системного файла не являются типовой процедурой исправления.

### Вариант исправления в конкретном случае

В одном из случаев ошибка воспроизводилась в `Get-RDSessionCollection`. В модуле `C:\Windows\System32\WindowsPowerShell\v1.0\Modules\RemoteDesktop\SessionDesktopCollection.psm1` выражение создания `ManagementScope` заменили на отдельное формирование строки URI:

```diff
-$scope = New-Object System.Management.ManagementScope("\\" + $ConnectionBroker + "\" + $wmiNamespace, $connectionOptions)
+$msuri = "\\" + $ConnectionBroker + "\" + $wmiNamespace
+$scope = New-Object System.Management.ManagementScope($msuri, $connectionOptions)
```

Это изменение системного модуля Microsoft, зависящее от версии Windows; сначала проверьте наличие поддерживаемого исправления у Microsoft. Перед изменением сохраните файл, его владельца и ACL для отката; после правки восстановите исходные владельца и права. Обновление Windows может заменить модуль. Повторите `Get-RDSessionCollection` и развёртывание PAM, затем проверьте результат.

[Microsoft: Get-RDSessionCollection](https://learn.microsoft.com/en-us/powershell/module/remotedesktop/get-rdsessioncollection)

---

## Отсутствие пути в реестре.

При запуске установки компонентов PAM на Windows Server возникает ошибка:

```

  attempts: 1

  cmd: powershell -ExecutionPolicy bypass -File .\\run-win-deploy.ps1 -Roles "role" -ServerFQDN "FQDN_server" -pfxPassword "PFX_password" -LogVerbose 3 -Clean true

  delta: '0:00:12.718705'

  end: '2025-06-20 12:43:30.616095'

  failed_when_result: true

  msg: non-zero return code

  rc: 1

  start: '2025-06-20 12:43:17.897389'

  stderr: |-

    Write-BaseLog : 2025-06-20 05:43:30 |

    *************************************************************************************

    *  Failed: Deployment error occurred: 2025-06-20 05:43:30 |

    *************************************************************************************

    *  Failed: Registry path is NOT found: HKLM:\SOFTWARE\Classes\Installer\Products

    *************************************************************************************

    *************************************************************************************

    At C:\Users\<USER>\AppData\Local\Temp\win-deploy\scripts\logger.psm1:41 char:5

    +     Write-BaseLog -inputMessage $logMessage -isError $true

    +     ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        + CategoryInfo          : NotSpecified: (улыбаюсь [Write-Error], WriteErrorException

        + FullyQualifiedErrorId : Microsoft.PowerShell.Commands.WriteErrorException,Write-BaseLog

  stderr_lines: <omitted>

  stdout: |-

```

Проверьте наличие ключа, представления реестра и права учётной записи, выполняющей развёртывание:

```powershell
Test-Path 'HKLM:\SOFTWARE\Classes\Installer\Products'
Get-Item 'HKLM:\SOFTWARE\Classes\Installer' -ErrorAction Stop
Get-Service msiserver
```

Сопоставьте состояние службы Windows Installer и журнал установки с требованиями версии PAM. Не устанавливайте произвольный MSI и не создавайте системные ветви реестра без установления причины; восстановление компонентов Windows выполняйте по процедуре Microsoft или совместно с поддержкой.
