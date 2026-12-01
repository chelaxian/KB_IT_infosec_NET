# ConsoleApp: массовое создание УЗ и ошибка «Resource ... is not found»

> **Версия:** Indeed PAM 3.4 · **Утилита:** `Pam.ConsoleApp.dll` (`indeed-pam-tools/console-app`)

## Симптом

При массовом создании управляемых учётных записей для списка серверов каждая команда `create-account` завершается ошибкой, хотя все ресурсы видны в консоли управления:

```text
=== srv-app-1 : ipam ===
Creating account 'ipam'... Error: Resource with computername='srv-app-1' is not found
Done.
=== srv-app-1 : ipam_user ===
Creating account 'ipam_user'... Error: Resource with computername='srv-app-1' is not found
Done.
```

## Причина

Поиск ресурса выполняется в базе PostgreSQL, которая чувствительна к регистру. Ресурсы были заведены в PAM с именами в **верхнем** регистре (`SRV-APP-1`), а в списке передавались имена в нижнем регистре (`srv-app-1`). PAM ищет именно то значение, которое получил в `--resource`, и не находит его.

## Решение

Передавайте имя ресурса в точно таком виде, как оно хранится в PAM. Если в консоли все имена в верхнем регистре, приведите значение в скрипте:

```bash
cd ~/IndeedPAM_3.4_RU/indeed-pam-tools/console-app

read -r -s -p 'Пароль сервисной УЗ ipam: ' IPAM_PASSWORD; echo
read -r -s -p 'Пароль УЗ ipam_user: ' IPAM_USER_PASSWORD; echo

while read -r RESOURCE; do
    RESOURCE_UC="${RESOURCE^^}"          # имя в верхнем регистре, как хранится в PAM

    echo "=== $RESOURCE_UC : ipam ==="
    dotnet ./Pam.ConsoleApp.dll create-account \
        --username ipam \
        --resource "$RESOURCE_UC" \
        --password "$IPAM_PASSWORD" \
        --description "сервисная УЗ с root-правами" \
        --policy <ИМЯ_ПОЛИТИКИ>

    echo "=== $RESOURCE_UC : ipam_user ==="
    dotnet ./Pam.ConsoleApp.dll create-account \
        --username ipam_user \
        --resource "$RESOURCE_UC" \
        --password "$IPAM_USER_PASSWORD" \
        --description "пользовательская УЗ без привилегий" \
        --policy <ИМЯ_ПОЛИТИКИ>
done <<'EOF'
srv-app-1
srv-app-2
srv-db-1
EOF
```

Что подставить:

| Параметр | Значение |
|---|---|
| `--resource` | Имя ресурса в PAM (проверьте регистр в консоли) |
| `--policy` | Имя политики паролей из консоли управления |
| Список после `<<'EOF'` | Имена серверов, по одному в строке |

Пароли вводятся через `read -s`: они не остаются в истории команд и в журнале терминала. Не передавайте их в параметрах командной строки скрипта.

> Не приводите весь список к верхнему регистру «вслепую»: сверьте один-два ресурса в консоли. Если часть имён создана в смешанном регистре, используйте точные значения из выгрузки ресурсов.

## Массовая установка отпечатков SSH-ключей

После создания УЗ и разрешений рядом с записями может отображаться красный восклицательный знак: у учётных записей не проставлены отпечатки ключей. Вручную по каждому ресурсу это долго, массовое решение — через консоль:

1. Откройте раздел **Ресурсы** и воспользуйтесь **расширенным поиском**: выберите ресурсы с ошибками отпечатка.
2. Выделите найденные ресурсы и запустите массовую операцию **«Получить отпечаток с ресурса»** (синхронизация).
3. Обновите список: восклицательные знаки должны исчезнуть, а проверка сервисных операций — завершаться успехом.

## Проверка

Запустите скрипт с сохранением вывода и убедитесь, что ошибок нет:

```bash
bash ./create-accounts.sh 2>&1 | tee /tmp/create-accounts.log
grep -c 'Error:' /tmp/create-accounts.log     # ожидается 0
```

В консоли у выбранных ресурсов должны появиться созданные учётные записи.

## Источник

- [Indeed PAM 3.4: автоматизация через ConsoleApp](https://docs.indeed-id.ru/privileged-access-manager/3.4/administration/console-app/)
