## 📑 Оглавление

- [Ошибки на этапе Start PAM and healthcheck](#ошибки-на-этапе-start-pam-and-healthcheck)
- [Проблемы с LDAPS соединением с доменом](#проблемы-с-ldaps-соединением-с-доменом)
- [LogServer remote server returned an error (500)](#logserver-remote-server-returned-an-error-500)
- [Name or service not known (ls 5080)](#name-or-service-not-known-ls-5080)
- [The supplied credential is invalid](#the-supplied-credential-is-invalid)
- [Исключение при вызове .ctor с 1 аргументами](#исключение-при-вызове-ctor-с-1-аргументами)
- [Отсутствие пути в реестре](#отсутствие-пути-в-реестре)

---

## Ошибки на этапе Start PAM and healthcheck

Ошибка на этапе `90#Start PAM and healthcheck` означает, что запуск или проверка работоспособности завершились ошибкой. Само название этапа не подтверждает успешную установку всех компонентов: проверьте журнал развёртывания и состояние сервисов.

Диагностика:

1. Выполняем попытку перехода в консоль администратора (`https://fqdn_management_server/mc`).

2. Если консоль не открывается или появляется форма аутентификации в PAM выполняем следующую команду на сервере управления:

```

sudo docker ps -a

```

Команда выведет состояние всех контейнеров на хосте. Проверяем у каких контейнеров установлен статус `Exited` (`pam-ca-certificates` - сервисный контейнер, должен быть в статусе `Exited`) - проверяем логи данных компонентов в директории.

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

В одном проектном случае доменное имя не совпадало с именами в сертификате контроллера, а доверенная цепочка для второго контроллера также требовала настройки. После использования имени конкретного контроллера и добавления нужного доверия подключение заработало. Это обходной вариант без автоматического переключения между контроллерами. Для отказоустойчивой схемы отдельно проверьте DNS, доступность каждого контроллера, доверенную цепочку и соответствие сертификатов тому имени, которое фактически использует PAM; выпуск и замену сертификатов согласуйте с владельцем PKI. Не отключайте проверку TLS.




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

Проверить файл pg_hba.conf, внести необходимые правки и выполнить применение изменений.

---

## The supplied credential is invalid.

В логах ошибка:

/etc/indeed/indeed-pam/logs/idp/
C:\inetpub\wwwroot\idp\logs\
```

2025-07-16 16:22:31.7353|65|ERROR|Microsoft.AspNetCore.Diagnostics.ExceptionHandlerMiddleware|An unhandled exception has occurred while executing the request.|Indeed.UserCatalog.Interfaces.UserCatalogException: Failed to get users  

---> System.DirectoryServices.Protocols.LdapException: The supplied credential is invalid.

```

Ошибка указывает на отказ при проверке учётных данных для чтения каталога; проверьте актуальность пароля, блокировку, область действия и применимую конфигурацию каталога. Сетевые и TLS-ошибки диагностируйте отдельно.

В одном проектном случае PAM сменил пароль управляемой учётной записи, а значение в конфигурации чтения каталога осталось прежним. После исправления конфигурации вход восстановился. Признак «пароль не истекает» в каталоге не исключает его смену политикой PAM. Проверьте назначенные и действующие по умолчанию политики, а также разделение учётных записей для чтения каталога и сервисных операций. Дальнейшую ротацию настройте в соответствии с политикой безопасности организации.

Используйте процедуру изменения конфигурации для установленной версии и схемы PAM, согласовав восстановление с администратором и поддержкой. Перед изменениями подготовьте резервную копию и план восстановления. Конфигурационные файлы и диагностические журналы могут содержать секреты: не размещайте их в публичных отчётах. После применения проверьте вход и журнал на тестовой учётной записи.

[Indeed PAM 3.4: изменение конфигурации](https://docs.indeed-id.ru/privileged-access-manager/3.4/configuration-change/).

---

## Исключение при вызове .ctor с 1 аргументами

Диагностика:

В логе Deploy ошибка следующего содержания:

```

stderr: |-

    Write-BaseLog : 2025-06-23 10:03:36 |

    *************************************************************************************

    *  Failed: Deployment error occurred: Исключение при вызове ".ctor" с "1" аргументами: "Invalid parameter "

    *************************************************************************************

    At C:\Users\<USER>\AppData\Local\Temp\win-deploy\scripts\logger.psm1:41 char:5

    +     Write-BaseLog -inputMessage $logMessage -isError $true

    +     ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

        + CategoryInfo          : NotSpecified: (улыбаюсь [Write-Error], WriteErrorException

        + FullyQualifiedErrorId : Microsoft.PowerShell.Commands.WriteErrorException,Write-BaseLog

```

При выполнении команды в PowerShell от имени администратора:

`Get-RDSessionCollection`

ошибка воспроизводится.



Решение:

В файле `C:\Windows\System32\WindowsPowerShell\v1.0\Modules\RemoteDesktop\SessionDesktopCollection.psm1` заменить значение 520 строки с:

```

$scope = New-Object System.Management.ManagementScope("\\" + $ConnectionBroker + "\" + $wmiNamespace, $connectionOptions)

```

На:

```

$msuri = "\\" + $ConnectionBroker + "\" + $wmiNamespace

$scope = New-Object System.Management.ManagementScope($msuri, $connectionOptions)

```

Запустить deploy повторно.



Подготовка к редактированию:

1. Щёлкните правой кнопкой мыши на файле SessionDesktopCollection.psm1.  

2. Выберите Свойства → вкладка Безопасность.  

3. В разделе Security выберите Advanced (Дополнительно).  

4. Временно измените владельца файла на вашего пользователя.  

5. Нажмите Change permissions (Изменить разрешения).  

6. Выдайте права на изменение файла локальным администраторам.



Действия после редактирования файла:

1. Уберите выданные права на изменения файла.  

2. Верните прежнего владельца файла (NT SERVICE\TrustedInstaller).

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

Варианты решения:

1. Выполнить инсталляцию любого msi файла;

2. Создать данный путь (`HKLM:\SOFTWARE\Classes\Installer\Products`) в реестре самостоятельно.

