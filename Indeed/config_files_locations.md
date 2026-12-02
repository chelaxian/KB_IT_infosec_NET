# Файлы конфигурации Indeed PAM: расположение и ключевые параметры

В смешанной установке (Windows + Linux) конфигурация лежит в разных каталогах. Ниже — сводка расположения файлов и основные блоки `appsettings.json`.

## Расположение

**Linux (серверы доступа и ресурсов):**

```text
/etc/indeed/indeed-pam/gateway-service/appsettings.json
/etc/indeed/indeed-pam/rdp-proxy/appsettings.json
/etc/indeed/indeed-pam/ssh-proxy/appsettings.json
/etc/indeed/indeed-pam/core/appsettings.json
/etc/indeed/indeed-pam/idp/appsettings.json
/etc/indeed/indeed-pam/logs/
```

**Windows, сервер управления (IIS):**

```text
C:\inetpub\wwwroot\pam\idp\appsettings.json
C:\inetpub\wwwroot\pam\core\appsettings.json
C:\inetpub\wwwroot\ls\clientApps.config
C:\inetpub\wwwroot\ls\targetConfigs\Pam.DbTarget.config
C:\inetpub\wwwroot\pam\mc\assets\config\config.prod.json
C:\inetpub\wwwroot\pam\uc\assets\config\config.prod.json
```

**Windows, сервер доступа (RDS):**

```text
C:\Program Files\Indeed\Indeed PAM\Gateway\Pam.Gateway.Service
C:\Program Files\Indeed\Indeed PAM\Gateway\ProxyApp
```

## Gateway Service: связь с Core и IdP

```json
{
  "Core": { "Url": "https://<pam-core>/pam/core", "RequestTimeout": "00:01:00" },
  "Auth": {
    "IdpUrl": "https://<pam-core>/pam/idp",
    "IdpRequiresHttps": true,
    "GatewaySecret": "<СЕКРЕТ_ШЛЮЗА>"
  },
  "GatewayService": { "Url": "https://<pam-gateway>:5443" },
  "Session": {
    "AgentConnectionTimeout": "00:01:00",
    "AgentHeartbeatTimeout": "00:00:20",
    "MaxDisconnectedDuration": "00:00:30"
  },
  "Media": { "MaxResolutionChangePercent": 25.0 },
  "Language": "ru"
}
```

## Хранилище записей (SMB)

```json
{
"Local": { "MediaDataRootDirectory": "C:\\ProgramData\\Indeed\\Indeed PAM\\MediaTemp" },
"Storage": {
  "Type": "SMB",
  "Settings": {
    "Root": "\\\\<media-host>\\IPAMStorage",
    "Domain": "<ДОМЕН>",
    "Login": "<служебная_УЗ>",
    "Password": "<ПАРОЛЬ>"
  }
}
}
```

См. также [Диагностика медиахранилища](media_storage_diagnostics.md).

## Подробный журнал

В блоке `NLog` меняется минимальный уровень журнала; для отладки видеозаписи у Gateway Service отдельное правило `Pam.Ffmpeg.Ffmpeg` пишет в `ffmpeg.log`:

```json
{
"NLog": {
  "variables": { "defaultMinLevel": "Trace" },
  "rules": {
    "1_Ffmpeg": {
      "logger": "Pam.Ffmpeg.Ffmpeg",
      "minLevel": "${defaultMinLevel}",
      "writeTo": "ffmpegFile",
      "final": true
    }
  }
}
}
```

После изменения перезапустите соответствующий компонент и верните уровень `Info`.

## Поиск УЗ по WinRM завершается ошибкой

```text
Не удалось выполнить поиск учетных записей. Ошибка: The WinRM client cannot process the request.
Default authentication may be used with an IP address under the following conditions:
the transport is HTTPS or the destination is in the TrustedHosts list, and explicit credentials are provided.
```

При подключении по IP WinRM может требовать HTTPS или `TrustedHosts` и явные учётные данные. Предпочтительно использовать FQDN с корректными DNS и Kerberos. Посмотрите текущее значение на Windows-хосте, который инициирует WinRM:

```powershell
Get-Item WSMan:\localhost\Client\TrustedHosts
# Изменение TrustedHosts выполняйте только после оценки доверия к целевому хосту.
```


`TrustedHosts` не удостоверяет подлинность целевого сервера. Для работы по HTTPS настройте сертификат и проверку имени; изменения списка применяйте на клиенте WinRM, который фактически выполняет сервисные операции.
