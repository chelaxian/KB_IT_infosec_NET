# Континент 4.2.1: Менеджер конфигурации на Astra Linux SE 1.7.3 под Wine

Пошаговая установка с нуля: SSH, ядро, драйвер ПАК «Соболь», Wine 8.0.1, CSP, Менеджер конфигурации (МК), RDP.

> **Статус.** Это неофициальный практический опыт (декабрь 2026), не связанный с компанией «Код Безопасности». Такая конфигурация (Wine из исходников, МК вне SE-Wrapper) не является поддерживаемой или сертифицированной. Если у вас есть полный комплект (диск дополнительного репозитория, `setup.sh`, ядро 5.15.0-33), идите по документу вендора «Installation. Admin Guide», раздел про установку МК на Astra Linux.
>
> Дистрибутивы вендора здесь не распространяются — получите их по своей лицензии.

## Обозначения

| Заглушка | Что подставить |
|---|---|
| `<ip>`, `<порт>` | адрес и SSH-порт сервера |
| `<юзер>` | учётная запись администратора на сервере |
| `<алиас>` | короткое имя подключения в `~/.ssh/config` |
| `<IP-ЦУС>` | адрес ЦУС |

## Быстрый путь: установка скриптом

`install.py` (рядом с ним должен лежать `server.sh`) запускается на вашем ПК и делает по SSH то, что описано в разделах 3–10 и 12–14: берёт нужные файлы из ISO, меняет ядро и ставит драйвер «Соболя», собирает Wine, ставит CSP и МК, создаёт ярлыки, сам перезагружает сервер и продолжает.

Что нужно на ПК (Windows или Linux):

- Python 3.8 или новее (библиотеку `paramiko` скрипт предложит установить сам);
- ISO комплекса `Continent-4.2.1-…-release-win.iso`;
- пакет `sobol_…astra1.7…amd64.deb` или каталог/ISO диска «Соболя» — если в сервере стоит плата.

ISO и драйвер удобно положить рядом со скриптом, тогда он найдёт их сам.

```bash
python install.py
```

Скрипт спросит адрес, порт, пользователя и путь к SSH-ключу (Enter — вход по паролю), при необходимости — пароль sudo, и если что-то не найдёт — путь к файлу. В Windows запускайте из PowerShell или cmd: в Git Bash не работает скрытый ввод пароля.

| Параметр | Что делает |
|---|---|
| `--check` | только проверить сервер, ничего не устанавливать |
| `--iso <путь>`, `--sobol <путь>` | где лежат ISO и драйвер |
| `--cus <IP-ЦУС>` | создать ярлык веб-мониторинга |
| `--no-rdp` | не ставить xrdp |
| `--rdp-unlock` | снимать блокировку экрана при переподключении по RDP (раздел 12) |
| `--force-reboot` | перезагружать, даже если на сервере есть сеансы |

- Пользователь должен иметь права sudo и полный уровень целостности (раздел 2). SSH-ключи и sudo без пароля скрипт не настраивает.
- На новом сервере будет две перезагрузки: после смены ядра и после установки CSP. Дольше всего собирается Wine.
- Обрыв связи не страшен: установка идёт на сервере службой `k421-install`, повторный запуск подключается к ней или продолжает с незавершённого шага. Журнал — `~/k421-install/install.log` на сервере.
- Новое ядро сначала загружается разово. Если за 30 минут после этой перезагрузки скрипт не подключился и не подтвердил ядро, сервер сам вернётся на прежнее — не выключайте ПК в это время.

> **Что проверено.** На уже настроенном сервере: `--check`, извлечение файлов из ISO и копирование, шаги префикса, файлов МК и ярлыков во временном профиле (окно входа МК открылось), ссылки и контрольные суммы, слежение за установкой с обрывом связи. **Целиком на чистом сервере скрипт не прогонялся:** смена ядра, сборка Wine, установка пакетов и перезагрузки написаны по разделам 3–7, но им ещё не выполнялись. Держите под рукой консоль или IPMI.

## 0. Что понадобится

- Сервер x86-64 с Astra Linux SE 1.7.3 и платой ПАК «Соболь» 4. Желательна консоль или IPMI — на случай, если после смены ядра сервер не загрузится.
- Проверено на уровне защищённости «Воронеж»: мандатный контроль целостности включён, мандатное управление доступом и замкнутая программная среда (ЗПС) выключены. С включённой ЗПС самособранный неподписанный Wine, по всей видимости, не запустится.
- ISO Континента 4.2.1 (`Continent-4.2.1-…-release-win.iso`): пакеты из `Linux/` и файлы `Setup/Continent/MS/Rus/CCM.msi`, `Data1.cab`.
- Диск ПАК «Соболь» 4.4: `Tools/SecurityCode/Setup/Linux/Astra 1.7/sobol_4.4-17-astra1.7-signed_amd64.deb`.
- Microsoft Visual C++ Redistributable 2015–2022 x64 — пакет `VC_redist.x64.exe` (раздел 8). ПК с Windows не нужен.
- Доступ сервера к `dl.astralinux.ru`, `dl.winehq.org`, `archive.debian.org`.

**Порядок важен.** CSP при первом запуске запоминает контрольные суммы `/boot` и системных библиотек. Поэтому ядро, драйверы и все системные пакеты ставятся **до** CSP (иначе см. раздел 13).

## 1. SSH

На клиенте (Linux / macOS):

```bash
ssh-keygen -t ed25519 -f ~/.ssh/<алиас>
cat ~/.ssh/<алиас>.pub
```

На клиенте (Windows PowerShell):

```powershell
ssh-keygen -t ed25519 -f $env:USERPROFILE\.ssh\<алиас>
type $env:USERPROFILE\.ssh\<алиас>.pub
```

На сервере под `<юзер>` — вставьте **свой** публичный ключ:

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
echo 'ssh-ed25519 AAAA... комментарий' >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
```

На клиенте в `~/.ssh/config`:

```
Host <алиас>
    HostName <ip>
    User <юзер>
    Port <порт>
    IdentityFile ~/.ssh/<алиас>
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
```

Если Windows-клиент пишет `Bad owner or permissions` или `UNPROTECTED PRIVATE KEY FILE`, выполните для каждого файла (имя пользователя Windows впишите буквально):

```powershell
icacls <файл> /inheritance:r
icacls <файл> /grant:r "<пользователь-windows>:F"
```

## 2. Учётная запись, sudo, уровень целостности

Используйте администратора, созданного при установке ОС (группа `astra-admin`).

У пользователей, добавленных позже, уровень целостности по умолчанию низкий (0). Даже `root` из такого сеанса получает «Отказано в доступе» на `/etc/sudoers.d`, `/etc/apt` и другие объекты с высоким уровнем.

```bash
pdp-id                        # уровень целостности текущего сеанса
pdp-ls -Md /etc/sudoers.d     # метка каталога
sudo pdpl-user <юзер>         # уровень пользователя
sudo pdpl-user -i 63 <юзер>   # повысить — только из сеанса с высоким уровнем, затем перезайти
```

**Необязательно: sudo без пароля.** Это снимает защиту паролем — делайте осознанно. Одного `NOPASSWD` мало: правило `%astra-admin` в `/etc/sudoers` стоит ниже `#includedir` и перекрывает его. Помогает `Defaults … !authenticate` (в имени файла не должно быть точки):

```bash
T=$(mktemp)
printf 'Defaults:%s !authenticate\n%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$USER" "$USER" > "$T"
sudo visudo -cf "$T" && sudo install -m 440 -o root -g root "$T" "/etc/sudoers.d/zzzz-$USER"
rm -f "$T"
sudo -k && sudo -n whoami     # ожидается: root
```

## 3. Репозитории 1.7.3

Берите замороженные репозитории: ветка `stable` уже ушла дальше 1.7.3. Строки `stable` и `cdrom:` в `/etc/apt/sources.list` и `sources.list.d` закомментируйте.

```bash
sudo tee /etc/apt/sources.list.d/astra-1.7.3.list >/dev/null <<'EOF'
deb https://dl.astralinux.ru/astra/frozen/1.7_x86-64/1.7.3/repository-base/ 1.7_x86-64 main contrib non-free
deb https://dl.astralinux.ru/astra/frozen/1.7_x86-64/1.7.3/repository-update/ 1.7_x86-64 main contrib non-free
deb https://dl.astralinux.ru/astra/frozen/1.7_x86-64/1.7.3/repository-main/ 1.7_x86-64 main contrib non-free
deb https://dl.astralinux.ru/astra/frozen/1.7_x86-64/1.7.3/repository-extended/ 1.7_x86-64 main contrib non-free
EOF
sudo apt update
```

## 4. Ядро под драйвер «Соболя»

Пакет `sobol` 4.4-17 содержит модуль только для **5.4.0-54-generic / hardened**. Проверить свой пакет:

```bash
dpkg-deb -c sobol_4.4-17-astra1.7-signed_amd64.deb | grep '\.ko'
```

Установите ядро:

```bash
sudo apt install linux-image-5.4.0-54-generic linux-astra-modules-5.4.0-54-generic
ls /boot/vmlinuz-5.4.0-54-generic     # файл должен существовать (не переименован)
```

Сначала **разовая** загрузка в новое ядро. Если оно не поднимется, следующая перезагрузка вернёт прежнее (`panic=30` перезагрузит сервер после паники ядра):

```bash
sudo cp -p /etc/default/grub /etc/default/grub.bak-sobol
# строки GRUB_DEFAULT может не быть (или она закомментирована) — поэтому удаляем и добавляем заново
sudo sed -i '/^GRUB_DEFAULT=/d; /^GRUB_DISABLE_SUBMENU=/d; s/^GRUB_CMDLINE_LINUX=""/GRUB_CMDLINE_LINUX="panic=30"/' /etc/default/grub
printf '\nGRUB_DEFAULT=saved\nGRUB_DISABLE_SUBMENU=y\n' | sudo tee -a /etc/default/grub >/dev/null
sudo update-grub
entry() { sudo grep -o "gnulinux-$1-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1; }
NEW=$(entry 5.4.0-54-generic); OLD=$(entry "$(uname -r)")
echo "NEW=$NEW"; echo "OLD=$OLD"      # обе строки непустые, иначе дальше не идти
sudo grub-set-default "$OLD"
sudo grub-reboot "$NEW"
sudo grub-editenv list
sudo reboot
```

На серверном железе перезагрузка может занимать 10–20 минут. Когда сервер поднялся и `uname -r` показывает `5.4.0-54-generic`, закрепите ядро:

```bash
NEW=$(sudo grep -o "gnulinux-5.4.0-54-generic-advanced-[0-9a-f-]*" /boot/grub/grub.cfg | head -1)
[ -n "$NEW" ] && sudo sed -i "s/^GRUB_DEFAULT=.*/GRUB_DEFAULT=$NEW/" /etc/default/grub && sudo update-grub
sudo grep -m1 'set default="gnulinux' /boot/grub/grub.cfg     # должен быть пункт 5.4.0-54
```

## 5. Драйвер ПАК «Соболь»

```bash
# из каталога, куда скопирован пакет
sudo apt-get install -y ./sobol_4.4-17-astra1.7-signed_amd64.deb   # в выводе: Device is present
```

Проверка:

```bash
lsmod | grep sobol
sudo lspci -k -d 10ee:        # плата видна как Xilinx 10ee:2014; "Kernel driver in use: sobol"
ls -l /dev/sobol
sobol -V                      # версии BIOS и ПЛИС платы
sudo timeout 20 dd if=/dev/sobol bs=64 count=1 | od -An -tx1       # случайные байты
```

Название «Соболь» в `lspci` не выводится — ищите по ID производителя чипа. Пакет `sobol-scheck`, прошивка с диска и инициализация платы не понадобились.

Без `/dev/sobol` в проверенной конфигурации CSP не получает энтропию, и вход в ЦУС не работает.

## 6. Wine 8.0.1 (WoW64) из исходников

В репозитории `extended` есть `wine` 7.0, но с ним МК не проверялся. Зависимости (установка пересобирает initramfs — ещё одна причина делать это до CSP):

```bash
sudo apt install -y gcc g++ make flex bison mingw-w64 libfreetype6-dev libx11-dev libxrandr-dev \
  libxi-dev libxcursor-dev libxrender-dev libxfixes-dev libxcomposite-dev libxxf86vm-dev \
  libgnutls28-dev libasound2-dev libpulse-dev libudev-dev libcups2-dev libsdl2-dev libkrb5-dev \
  libfontconfig1-dev libosmesa6-dev libvulkan-dev libxml2-dev libgstreamer1.0-dev \
  libgstreamer-plugins-base1.0-dev libvkd3d-dev libusb-1.0-0-dev
sudo apt install -y xvfb unixodbc unixodbc-dev odbcinst cabextract p7zip-full imagemagick
```

Сборка. `nohup` по SSH не спасает — процесс убивается при отключении, поэтому используется `systemd-run`:

```bash
mkdir -p ~/build/obj && cd ~/build
wget https://dl.winehq.org/wine/source/8.0/wine-8.0.1.tar.xz
sha256sum wine-8.0.1.tar.xz
# 22035f3836b4f9c3b1940ad90f9b9e3c1be09234236d2a80d893180535c75b7d  (подпись: wine-8.0.1.tar.xz.sign)
tar xf wine-8.0.1.tar.xz
cd obj
../wine-8.0.1/configure --prefix=/opt/wine-8.0.1 --enable-archs=i386,x86_64
sudo systemd-run --unit=wine-build --uid="$USER" --gid="$(id -gn)" --working-directory="$PWD" \
  /bin/sh -c 'make -j"$(nproc)" > make.log 2>&1'
systemctl is-active wine-build     # дождитесь, пока перестанет быть active
tail -n 3 make.log                 # в конце: Wine build complete.
sudo make install
```

Предупреждения `configure` про OpenCL, pcap, SANE, V4L2, gphoto для МК несущественны.

Ссылки в `PATH` (отдельного `wine64` в этой сборке нет):

```bash
for b in wine wineboot winecfg wineserver; do sudo ln -sfn /opt/wine-8.0.1/bin/$b /usr/local/bin/$b; done
sudo ln -sfn /opt/wine-8.0.1/bin/wine /usr/local/bin/wine64
wine --version
```

Gecko и Mono:

```bash
cd ~/build
wget https://dl.winehq.org/wine/wine-gecko/2.47.3/wine-gecko-2.47.3-x86.msi \
     https://dl.winehq.org/wine/wine-gecko/2.47.3/wine-gecko-2.47.3-x86_64.msi \
     https://dl.winehq.org/wine/wine-mono/7.4.0/wine-mono-7.4.0-x86.msi
sha256sum *.msi
# e5b9b06d3ce355646a8d2e72e044e37e1e0c8d18464eb1985adcd187a7f48e01  wine-gecko-2.47.3-x86.msi
# a53ee954392b6d1fe3d68545f6e4e2a97afbc8dc8b03a8b443349545ce139675  wine-gecko-2.47.3-x86_64.msi
# 6413ff328ebbf7ec7689c648feb3546d8102ded865079d1fbf0331b14b3ab0ec  wine-mono-7.4.0-x86.msi
sudo mkdir -p /opt/wine-8.0.1/share/wine/gecko /opt/wine-8.0.1/share/wine/mono
sudo cp wine-gecko-*.msi /opt/wine-8.0.1/share/wine/gecko/
sudo cp wine-mono-*.msi /opt/wine-8.0.1/share/wine/mono/
```

Проверьте обе разрядности (под обычным пользователем, в графическом сеансе или через `xvfb-run -a`):

```bash
wine cmd /c 'echo %PROCESSOR_ARCHITECTURE%'                               # AMD64
wine 'C:\windows\syswow64\cmd.exe' /c 'echo %PROCESSOR_ARCHITECTURE%'     # x86
```

## 7. CSP, SE-Wrapper, csum2020

Ставьте все пакеты **одной** командой, иначе `apt --fix-broken` удалит `se-wrapper`. Пакеты `liblnk` берутся из архива Debian.

```bash
sudo mkdir -p /mnt/k4 && sudo mount -o loop,ro <путь>/Continent-4.2.1-…-release-win.iso /mnt/k4
mkdir -p ~/mk-debs && cd ~/mk-debs
cp /mnt/k4/Linux/CSP/*.deb /mnt/k4/Linux/csum/*.deb /mnt/k4/Linux/se-wrapper/*.deb .
B=http://archive.debian.org/debian/pool/main/libl/liblnk
wget $B/liblnk1_20181227-1_amd64.deb $B/liblnk-utils_20181227-1_amd64.deb
sudo apt-get install -s ./*.deb | grep -E '^(Inst|Remv)'    # строк Remv быть не должно
sudo apt-get install -y ./*.deb
systemctl status csp
```

CSP должен стартовать после драйвера «Соболя» (на эталоне этот порядок перезагрузкой не проверялся):

```bash
sudo mkdir -p /etc/systemd/system/csp.service.d
printf '[Unit]\nAfter=sobol.service\nWants=sobol.service\n' | sudo tee /etc/systemd/system/csp.service.d/sobol.conf >/dev/null
sudo systemctl daemon-reload
sudo reboot
```

Журнал CSP: `/var/log/csp.log`.

## 8. Префикс Wine и библиотеки Visual C++

Разделы 8–10 выполняйте под тем пользователем, который будет работать с МК (без `sudo`; по документации вендора МК работает только под одним пользователем), удобнее — в терминале его графической сессии.

```bash
export WINEPREFIX="$HOME/.wine"     # проверьте, что в ~/.profile не задан другой
wine wineboot -i
for a in x86 x86_64; do wine msiexec /i /opt/wine-8.0.1/share/wine/gecko/wine-gecko-2.47.3-$a.msi /qn; done
```

Нужен `VC_redist.x64.exe` — Microsoft Visual C++ Redistributable 2015–2022 **x64** ([официальная страница](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)). Он же вложен в `Setup/Continent/MS/Rus/setup.exe` на ISO, откуда его достаёт `install.py`. Установщик Microsoft не запускается — библиотеки извлекаются `cabextract`:

```bash
mkdir -p ~/mk-vcrt && cd ~/mk-vcrt      # положите сюда VC_redist.x64.exe
cabextract -q -d outer VC_redist.x64.exe
for f in outer/*; do if head -c4 "$f" | grep -q MSCF; then cabextract -q -d dll "$f"; fi; done
for f in dll/*.dll_amd64; do n=${f##*/}; cp -f "$f" "$WINEPREFIX/drive_c/windows/system32/${n%_amd64}"; done
ls "$WINEPREFIX/drive_c/windows/system32/mfc140u.dll"
```

Без переопределений Wine берёт встроенную `msvcp140`, даже если настоящая лежит в `system32`; `winetricks vcrun2019` оказалось недостаточно. Список — из `WineDllOverrides.bat`, который вендор вкладывает в свой установщик:

```bash
for d in concrt140 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids \
         vcamp140 vccorlib140 vcomp140 vcruntime140 vcruntime140_1; do
  wine reg add 'HKCU\Software\Wine\DllOverrides' /v $d /d native,builtin /f
done
```

## 9. Файлы МК

Штатная установка в Wine 8.0 не работает: `setup.exe` рисует чёрное окно, `msiexec /i CCM.msi /qn` ничего не делает. Файлы извлекаются `msiextract` из msitools **0.101** (версия 0.98 этот MSI не читает). Системная установка не нужна — пакеты распаковываются в домашний каталог:

```bash
export WINEPREFIX="$HOME/.wine"
mkdir -p ~/msit/{in,deb,root,out} && cd ~/msit/deb
B=http://archive.debian.org/debian/pool/main
wget $B/m/msitools/msitools_0.101+repack-1_amd64.deb \
     $B/m/msitools/libmsi0_0.101+repack-1_amd64.deb \
     $B/g/gcab/libgcab-1.0-0_1.2-3~deb10u1_amd64.deb \
     $B/libg/libgsf/libgsf-1-114_1.14.45-1_amd64.deb
for f in *.deb; do dpkg-deb -x "$f" ../root; done

sudo mkdir -p /mnt/k4 && sudo mount -o loop,ro <путь>/Continent-4.2.1-…-release-win.iso /mnt/k4   # после перезагрузки — заново
cp /mnt/k4/Setup/Continent/MS/Rus/{CCM.msi,Data1.cab} ~/msit/in/
cd ~/msit/in
LD_LIBRARY_PATH="$HOME/msit/root/usr/lib/x86_64-linux-gnu" "$HOME/msit/root/usr/bin/msiextract" -C ~/msit/out CCM.msi

ID="$WINEPREFIX/drive_c/Program Files/Security Code/Continent"
mkdir -p "$ID" && cp -a ~/msit/out/"Program Files/Security Code/Continent/." "$ID/"
find "$ID" -type f | wc -l       # на проверенном дистрибутиве — 50 (CCM/, IControl/, Tools/)
```

## 10. Запуск и ярлыки

```bash
export WINEPREFIX="$HOME/.wine"
cd "$WINEPREFIX/drive_c/Program Files/Security Code/Continent/CCM"
LANG=ru_RU.UTF-8 LC_ALL=ru_RU.UTF-8 wine CCM.exe
```

Значок как в Windows (из каталога `CCM`):

```bash
mkdir -p ~/.local/share/icons
7z x -y -o/tmp/ccm-icon CCM.exe >/dev/null
convert /tmp/ccm-icon/.rsrc/0/ICON/1.ico ~/.local/share/icons/continent-ccm.png
```

Ярлыки на рабочем столе (МК и веб-мониторинг):

```bash
cat > ~/Desktop/ccm.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Континент — Менеджер конфигурации
Exec=env WINEPREFIX=$HOME/.wine wine "$HOME/.wine/drive_c/Program Files/Security Code/Continent/CCM/CCM.exe"
Icon=$HOME/.local/share/icons/continent-ccm.png
Terminal=false
Categories=Utility;
EOF

cat > ~/Desktop/continent-web.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Континент — Мониторинг
Exec=firefox https://<IP-ЦУС>/login-page
Icon=firefox
Categories=Network;
EOF

chmod 755 ~/Desktop/ccm.desktop ~/Desktop/continent-web.desktop
```

Сетевой доступ: МК → ЦУС по TCP 444, веб-мониторинг по TCP 443. При частном удостоверяющем центре браузер один раз предупредит о сертификате.

## 11. SE-Wrapper: не регистрируйте МК

На проверенном дистрибутиве подписи манифестов МК (`Tools/*_integrity.sign`) не проходят `csum2020 verify`, хотя файлы побайтно совпадают с ISO (то же самое с `csum2020` для Windows).

Зарегистрированное приложение не проходит ежечасную проверку `se-wrapper -d check` из crontab пользователя `root`, после чего **убиваются все процессы, в командной строке которых есть `CCM.exe`** (включая SSH-оболочку, где это имя упомянуто).

Если уже зарегистрировали и других приложений в списке нет:

```bash
sudo mv /usr/share/se-wrapper/etc/appConfig.json /usr/share/se-wrapper/etc/appConfig.json.disabled
```

Следствие: МК работает **вне контроля SE-Wrapper**. Если это недопустимо по вашим требованиям, уточните у производителя.

## 12. RDP

```bash
sudo apt install xrdp xorgxrdp
# TLS: пользователю xrdp нужен доступ к ключу. Делайте до первых сеансов (на эталоне не проверялось)
sudo adduser xrdp ssl-cert && sudo systemctl restart xrdp
```

Порт 3389; не открывайте его в интернет — используйте VPN. Если клиент сохраняет логин и пароль, вход в xrdp происходит автоматически.

- **Не перезапускайте xrdp при активном сеансе**: вместе с ним перезапустится `xrdp-sesman`, и сеанс (с открытым МК) потеряется.
- FLY блокирует экран через 10 минут, а вставка из буфера на экране блокировки не работает. Поэтому при переподключении по RDP пароль приходится вводить руками.

**Необязательно: снимать блокировку при переподключении.** Это осознанное послабление: xrdp уже проверил пароль, и при переподключении разблокируется только этот RDP-сеанс.

```bash
sudo cp -a /etc/xrdp/reconnectwm.sh /root/reconnectwm.sh.orig
sudo tee -a /etc/xrdp/reconnectwm.sh >/dev/null <<'EOF'

# xrdp has already authenticated the user, so unlock FLY on this RDP session only
for s in $(loginctl show-user "$(id -u)" -p Sessions --value); do
    if [ "$(loginctl show-session "$s" -p Display --value)" = "${DISPLAY%.*}" ]; then
        loginctl unlock-session "$s"
    fi
done
xset s reset
EOF
```

Проверка: `loginctl list-sessions`, затем `loginctl show-session <id> -p LockedHint`.

## 13. Контроль целостности CSP после изменений

Эталон `/etc/csp/integrity/sys.checksum` охватывает `/boot` (GRUB, ядра, initrd) и системные библиотеки. Любое изменение — `update-grub`, обновление пакетов, пересборка initramfs — даёт «system files are corrupted» / «Нарушена целостность системных файлов», а в МК — ошибку 10057.

Сначала выясните, **что** изменилось:

```bash
sudo python3 -I - <<'EOF'
import xml.etree.ElementTree as ET, os, time
ref = os.stat('/etc/csp/integrity/sys.checksum').st_mtime
for r in ET.parse('/etc/csp/integrity/sys.checksum').getroot():
    base = r.get('path')
    for f in r.iter('file'):
        n = f.get('path')
        p = base if os.path.basename(base) == n and not os.path.isdir(base) else os.path.join(base, n)
        if not os.path.exists(p): print('нет файла', p)
        elif os.stat(p).st_ctime > ref: print(time.ctime(os.stat(p).st_ctime), p)
EOF
```

Если это ваши изменения, пересчитайте эталон. Если нет — это инцидент, не пересчитывайте.

```bash
sudo mv /etc/csp/integrity/sys.checksum /root/csp-sys.checksum.bak
sudo systemctl restart csp; sleep 25; sudo tail -n 30 /var/log/csp.log   # эталон создаётся заново
sudo systemctl restart csp; sleep 25; sudo tail -n 30 /var/log/csp.log   # проверка проходит без ошибок целостности
```

Штатный способ по документации вендора — повторить контроль целостности в «Код Безопасности CSP».

## 14. Итоговая проверка

После финальной перезагрузки:

```bash
uname -r                             # 5.4.0-54-generic
lsmod | grep sobol && ls -l /dev/sobol
systemctl is-active sobol csp
sudo tail -n 30 /var/log/csp.log     # без ошибок энтропии и целостности
wine --version                       # wine-8.0.1
```

Затем запустите МК и войдите в ЦУС. Строки `ERROR | TLS-подключение закрыто` в `csp.log` встречаются и на рабочей системе.

## 15. Диагностика

| Симптом | Причина | Решение |
|---|---|---|
| МК открывается, при входе ошибка 10057 | CSP: нет `/dev/sobol` или не прошёл контроль целостности | смотреть `/var/log/csp.log`; разделы 4–5 или 13 |
| «Невозможно набрать энтропию из /dev/sobol», `csp-daemon` падает | нет драйвера или не то ядро | разделы 4–5 |
| «system files are corrupted» | изменились файлы из эталона | раздел 13 |
| `unimplemented function … msvcp140.dll … _Rethrow_future_exception` | используется встроенная `msvcp140` | переопределения DLL, раздел 8 |
| `mfc140u.dll not found` | не распакованы библиотеки | раздел 8 |
| Чёрное окно установщика | штатный установщик не работает в Wine | раздел 9 |
| МК и оболочки с `CCM.exe` в команде периодически убиваются | МК зарегистрирован в SE-Wrapper | раздел 11 |
| `apt --fix-broken` хочет удалить `se-wrapper` | пакеты ставились по отдельности | раздел 7 |
| `root` получает «Отказано в доступе» в `/etc` | низкий уровень целостности сеанса | раздел 2 |
| `NOPASSWD` не действует | правило `%astra-admin` перекрывает | раздел 2 |
| RDP при переподключении снова просит пароль | блокировка экрана FLY | раздел 12 |
| Сборка Wine обрывается после отключения SSH | процесс убит вместе с сеансом | `systemd-run`, раздел 6 |
