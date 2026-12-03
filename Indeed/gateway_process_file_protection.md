# Защита процессов и файлов на сервере Indeed PAM Gateway

На сервере доступа PAM Gateway фильтрация процессов ограничивает запуск приложений в пользовательской RDS-сессии, а защита файлов контролирует, какие программы могут открывать критичные файлы и каталоги. Эти механизмы настраиваются отдельно.

> Примеры путей относятся к Indeed PAM 3.4 и стандартному каталогу установки. Сверьте их с конфигурацией конкретного сервера и документацией установленной версии.

## Как связаны процессы и файлы

```mermaid
flowchart LR
    U[Пользователь RDS] --> P[Родительский процесс]
    P -->|Запуск приложения| F[Фильтр процессов]
    F -->|Разрешено| A[Приложение]
    A -->|Открытие файла| G[Защита файлов]
    G -->|Разрешённый процесс| D[Защищённый файл или каталог]
```

| Механизм | Файл | Что проверяется |
| --- | --- | --- |
| Запуск процессов | `Gateway\ProcessCreateHook\processprotection.settings.json` | Пользователь, родительский процесс и путь запускаемого приложения |
| Доступ к файлам | `Gateway\Service\filesprotection.settings.json` | Защищённый путь и исполняемый модуль, который пытается его открыть |

Пути в таблице приведены относительно `C:\Program Files\Indeed\Indeed PAM\`.

## Проверка фильтра процессов

Файл правил:

```powershell
$processConfig = 'C:\Program Files\Indeed\Indeed PAM\Gateway\ProcessCreateHook\processprotection.settings.json'
Test-Path -LiteralPath $processConfig
$rules = Get-Content -LiteralPath $processConfig -Raw | ConvertFrom-Json
$rules.WhiteListRules | Select-Object Comment, ParentProcessPaths, ApplicationPaths
$rules.BlackListRules | Select-Object Comment, ParentProcessPaths, ApplicationPaths
```

Правило содержит комментарий `Comment`, список родительских процессов `ParentProcessPaths` и список запускаемых приложений `ApplicationPaths`. В документации `WhiteListRules` описывает разрешённые, а `BlackListRules` — запрещённые сочетания. Для диагностики важно сравнивать оба пути: разрешения для одного исполняемого файла недостаточно, если его запускает другой родительский процесс.

Например, правило для SSH-клиента в массиве `WhiteListRules` может выглядеть так:

```json
{
  "Comment": "SSH",
  "ParentProcessPaths": [
    "C:\\Program Files\\Indeed\\Indeed PAM\\Gateway\\ProxyApp\\Pam.Proxy.App.exe"
  ],
  "ApplicationPaths": [
    "C:\\Program Files\\Indeed\\Indeed PAM\\Gateway\\SshClient\\Pam.Putty.exe"
  ]
}
```

Это один объект внутри существующего массива, а не содержимое всего файла. Перед изменением сохраните текущую конфигурацию, проверьте наличие файлов и добавляйте правило, только если нужного сочетания ещё нет:

```powershell
Copy-Item -LiteralPath $processConfig -Destination "$processConfig.bak"
Test-Path -LiteralPath 'C:\Program Files\Indeed\Indeed PAM\Gateway\ProxyApp\Pam.Proxy.App.exe'
Test-Path -LiteralPath 'C:\Program Files\Indeed\Indeed PAM\Gateway\SshClient\Pam.Putty.exe'
```

После редактирования проверьте синтаксис повторным `ConvertFrom-Json`. В учебном сценарии после настройки ProcessCreateHook сервер Windows перезагружается; запланируйте это с учётом активных сессий.

### Сравнение со штатным шаблоном

В учебной установке PAM 3.4 рядом с действующим файлом находится `processprotection.settings.sample.json`: в нём приведён расширенный набор правил, включая примеры для браузеров и SSH-клиента. Посмотрите, доступен ли он в вашей поставке, и сравните правила перед изменением действующей конфигурации:

```powershell
$sampleConfig = Join-Path (Split-Path $processConfig) 'processprotection.settings.sample.json'
Test-Path -LiteralPath $sampleConfig
$sampleRules = Get-Content -LiteralPath $sampleConfig -Raw | ConvertFrom-Json
Compare-Object ($rules.WhiteListRules | ForEach-Object Comment) ($sampleRules.WhiteListRules | ForEach-Object Comment)
```

Сравнение комментариев помогает найти различающиеся правила, но не проверяет совпадение путей внутри правил. Откройте нужные объекты и сопоставьте `ParentProcessPaths` и `ApplicationPaths`. Сохраните действующие пользовательские настройки: полная замена файла шаблоном может их удалить.

### Проверка с пользовательской сессией

1. Создайте тестовое подключение через PAM и войдите на ресурс обычной учётной записью, не входящей в локальные администраторы сервера RDS.
2. Проверьте запуск разрешённого приложения и работу нужного протокола, например SSH через PAM.
3. Проверьте ограничения на приложении, запуск которого по вашей политике должен быть запрещён.
4. Если приложение не запускается, сопоставьте путь к нему и его родительскому процессу с правилами на сервере доступа.

По документации Indeed для локальных администраторов RDS, служебных учётных записей `LOCAL_SYSTEM`, `LOCAL_SERVICE`, `NETWORK_SERVICE` и ряда системных родительских процессов предусмотрены исключения. Поэтому успешный запуск из административной сессии сам по себе не подтверждает работу пользовательских ограничений.

## Защита файлов

Проверка конфигурации:

```powershell
$fileConfig = 'C:\Program Files\Indeed\Indeed PAM\Gateway\Service\filesprotection.settings.json'
Test-Path -LiteralPath $fileConfig
$fileRules = Get-Content -LiteralPath $fileConfig -Raw | ConvertFrom-Json
$fileRules.VulnerableFiles | Select-Object Path, AllowedProcesses
```

В массиве `VulnerableFiles` параметр `Path` задаёт файл или каталог, а `AllowedProcesses` — исполняемые модули, которым разрешён доступ. По умолчанию критичные файлы PAM уже включены в конфигурацию. Перед изменением сохраните исходный файл и проверьте JSON:

```powershell
Copy-Item -LiteralPath $fileConfig -Destination "$fileConfig.bak"
Get-Content -LiteralPath $fileConfig -Raw | ConvertFrom-Json | Out-Null
```

После изменения **файла защиты файлов** документация предписывает перезапустить службу `Pam.Service`:

```powershell
Restart-Service -Name 'Pam.Service'
Get-Service -Name 'Pam.Service'
```

Планируйте перезапуск с учётом пользователей сервера доступа. Проверяйте доступ к защищённому объекту из разрешённого процесса и из процесса, которому доступ не предоставлен. Локальные администраторы сервера имеют доступ к файлам независимо от этих ограничений.

## Источники и связанные статьи

- [Indeed PAM 3.4: фильтрация процессов и файловой системы](https://docs.indeed-id.ru/privileged-access-manager/3.4/security-recommendations/process-filtering-and-file-security/).
- [Курс Indeed PAM 3.4: установка компонентов сервера доступа](https://edu.indeed-id.ru/mod/lesson/view.php?id=456).
- [Установка Indeed PAM на Windows](install_windows.md).
- [Диагностика сервисных подключений](service_connection_diagnostics.md).

[← К содержанию базы знаний](README.md)
