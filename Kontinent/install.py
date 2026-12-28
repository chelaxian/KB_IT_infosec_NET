#!/usr/bin/env python3
"""Установка МК «Континент» 4.2.1 на Astra Linux SE 1.7.3 по SSH.

    python install.py            # всё спросит сам
    python install.py --check    # только проверить сервер

Нужны ISO комплекса (…-release-win.iso) и, если в сервере есть плата «Соболь»,
пакет драйвера sobol_*astra1.7*_amd64.deb. Подробности — в README.md.
"""
import argparse
import base64
import codecs
import getpass
import glob
import hashlib
import importlib
import io
import os
import re
import shlex
import site
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REMOTE_DIR = 'k421-install'
UNIT = 'k421-install'
YES = ('y', 'yes', 'д', 'да')
ISO_NAMES = ('Continent-4.2*release-win.iso', '*/Continent-4.2*release-win.iso')
SOBOL_DISC = 'Tools/SecurityCode/Setup/Linux/Astra 1.7'
SOBOL_NAMES = tuple(prefix + 'sobol_*astra1.7*amd64.deb' for prefix in
                    ('', '*/', SOBOL_DISC + '/', '*/' + SOBOL_DISC + '/'))
# запускается службой systemd: переживает обрыв SSH, а код выхода остаётся в файле rc
LAUNCHER = b'''#!/bin/sh
cd "$(dirname "$0")" || exit 1
/bin/bash ./server.sh install "$1" >>install.log 2>&1
echo $? >rc
'''


def ask(prompt, default=''):
    return input(prompt + ' ').strip() or default


class Iso:
    """Чтение ISO 9660 / Joliet без монтирования и сторонних программ."""

    def __init__(self, path):
        self.f = open(path, 'rb')
        self.root, self.enc = None, 'ascii'
        for sector in range(16, 64):
            vd = self.read(sector, 2048)
            if vd[1:6] != b'CD001' or vd[0] == 255:
                break
            joliet = vd[0] == 2 and vd[88:91] in (b'%/@', b'%/C', b'%/E')
            if vd[0] == 1 and self.root is None or joliet:
                self.root = struct.unpack_from('<I', vd, 158)[0], struct.unpack_from('<I', vd, 166)[0]
                self.enc = 'utf-16-be' if joliet else 'ascii'
        if not self.root:
            sys.exit(f'Это не образ ISO 9660: {path}')

    def read(self, sector, size):
        self.f.seek(sector * 2048)
        return self.f.read(size)

    def listdir(self, node):
        data, pos, out = self.read(*node), 0, {}
        while pos < len(data):
            length = data[pos]
            if not length:                      # запись не пересекает границу сектора
                pos = (pos // 2048 + 1) * 2048
                continue
            raw = data[pos + 33:pos + 33 + data[pos + 32]]
            if raw not in (b'\x00', b'\x01'):
                name = raw.decode(self.enc).split(';')[0].rstrip('.')
                out[name] = (struct.unpack_from('<I', data, pos + 2)[0],
                             struct.unpack_from('<I', data, pos + 10)[0])
            pos += length
        return out

    def find(self, path):
        node = self.root
        for part in path.split('/'):
            entries = {k.lower(): v for k, v in self.listdir(node).items()}
            if part.lower() not in entries:
                sys.exit(f'В образе нет {path} — это точно нужный ISO?')
            node = entries[part.lower()]
        return node

    def files(self, path):
        return sorted(self.listdir(self.find(path)))

    def data(self, path):
        return self.read(*self.find(path))


def shield_extract(blob, suffix):
    """Достаёт файл, вложенный в setup.exe от InstallShield."""
    pos = blob.find(b'InstallShield\x00', 0x1000)
    while pos >= 0 and not 0 < struct.unpack_from('<H', blob, pos + 14)[0] < 100:
        pos = blob.find(b'InstallShield\x00', pos + 1)
    if pos < 0:
        sys.exit('В setup.exe не найдено оглавление вложенных файлов.')
    count, pos = struct.unpack_from('<H', blob, pos + 14)[0], pos + 46
    for _ in range(count):
        name = blob[pos:pos + 260].split(b'\x00')[0]
        flags, _unused, size = struct.unpack_from('<III', blob, pos + 260)
        pos += 312
        if name.lower().endswith(suffix.lower()):
            data = blob[pos:pos + size]
            if not flags & 6:
                return data
            key = [b ^ (0x13, 0x35, 0x86, 0x07)[i % 4] for i, b in enumerate(name)]
            span = 1024 if flags & 4 else size
            mask = bytes(0xFF ^ key[i % len(key)] for i in range(span))
            mask = (mask * (size // span + 1))[:size]
            swapped = data.translate(bytes(((c << 4) | (c >> 4)) & 0xFF for c in range(256)))
            return (int.from_bytes(swapped, 'little') ^ int.from_bytes(mask, 'little')).to_bytes(size, 'little')
        pos += size
    sys.exit(f'В setup.exe нет {suffix.decode()}')


def find_local(patterns):
    for root in dict.fromkeys((os.getcwd(), HERE)):
        for pattern in patterns:
            hits = sorted(glob.glob(os.path.join(glob.escape(root), pattern)))
            if hits:
                return hits[-1]
    return ''


def read_file(path):
    with open(path, 'rb') as f:
        return f.read()


def sobol_package(path):
    """(имя, содержимое) драйвера из .deb, каталога или ISO диска «Соболя»."""
    if path.lower().endswith('.iso'):
        iso = Iso(path)
        names = [n for n in iso.files(SOBOL_DISC) if n.startswith('sobol_')]
        if not names:
            sys.exit(f'В {path} нет пакета sobol_*.deb')
        return names[-1], iso.data(f'{SOBOL_DISC}/{names[-1]}')
    if os.path.isdir(path):
        hits = sorted(glob.glob(os.path.join(glob.escape(path), '**', 'sobol_*astra1.7*amd64.deb'), recursive=True))
        if not hits:
            sys.exit(f'В {path} нет sobol_*astra1.7*amd64.deb')
        path = hits[-1]
    name = os.path.basename(path)
    return name if name.startswith('sobol_') else 'sobol_driver.deb', read_file(path)


def iso_payload(path, state):
    iso, out = Iso(path), {}
    if state['csp'] == '0':
        for folder in ('Linux/CSP', 'Linux/csum', 'Linux/se-wrapper'):
            for name in iso.files(folder):
                if name.endswith('.deb'):
                    out[f'debs/{name}'] = iso.data(f'{folder}/{name}')
    if state['mk'] == '0':
        for name in ('CCM.msi', 'Data1.cab'):
            out[f'ms/{name}'] = iso.data(f'Setup/Continent/MS/Rus/{name}')
    if state['vcrt'] == '0':
        setup = iso.data('Setup/Continent/MS/Rus/setup.exe')
        out['VC_redist.x64.exe'] = shield_extract(setup, b'VC_redist.x64.exe')
    return out


def load_paramiko():
    try:
        import paramiko
    except ImportError:
        if ask('Нужна библиотека paramiko. Установить через pip? [Y/n]', 'y').lower() not in YES:
            sys.exit('Установите её: python -m pip install paramiko')
        user = [] if sys.prefix != sys.base_prefix else ['--user']
        subprocess.check_call([sys.executable, '-m', 'pip', 'install', *user, 'paramiko'])
        site.addsitedir(site.getusersitepackages())
        importlib.invalidate_caches()
        import paramiko
    return paramiko


class Remote:
    def __init__(self, paramiko, host, port, user, key, pw):
        self.ssh, self.host, self.port, self.user, self.key, self.pw = paramiko, host, port, user, key, pw
        self.lost = (OSError, EOFError, paramiko.SSHException)
        self.passphrase = self.sudo_pw = self.cli = None
        self.sudo_free = False

    def open(self):
        ssh = self.ssh
        known = os.path.expanduser('~/.ssh/known_hosts')

        class Confirm(ssh.MissingHostKeyPolicy):
            def missing_host_key(self, client, name, key):
                digest = base64.b64encode(hashlib.sha256(key.asbytes()).digest()).decode().rstrip('=')
                if ask(f'Неизвестный сервер {name}: {key.get_name()} SHA256:{digest}\nДоверять ему? [y/N]').lower() not in YES:
                    sys.exit('Подключение отменено.')
                os.makedirs(os.path.dirname(known), exist_ok=True)
                with open(known, 'a', encoding='ascii') as f:
                    f.write(f'\n{name} {key.get_name()} {key.get_base64()}\n')
                client.get_host_keys().add(name, key.get_name(), key)

        if self.cli:
            self.cli.close()
        cli = ssh.SSHClient()
        cli.load_system_host_keys()
        cli.set_missing_host_key_policy(Confirm())
        opts = dict(hostname=self.host, port=self.port, username=self.user, timeout=20,
                    banner_timeout=30, auth_timeout=30, look_for_keys=False, allow_agent=False)
        if self.key:
            opts['key_filename'] = self.key
            opts['passphrase'] = self.passphrase
        else:
            opts['password'] = self.pw
        try:
            cli.connect(**opts)
        except ssh.PasswordRequiredException:
            self.passphrase = getpass.getpass('Фраза-пароль ключа: ')
            return self.open()
        cli.get_transport().set_keepalive(30)
        self.cli = cli

    def run(self, cmd, root=False, check=True, raw=False):
        if root:
            sudo = 'sudo -n' if self.sudo_free else "sudo -S -p ''"
            cmd = f'{sudo} sh -c {shlex.quote("exec 2>&1; " + cmd)}'
        stdin, stdout, stderr = self.cli.exec_command(cmd, timeout=900)
        if root and not self.sudo_free:
            stdin.write(self.sudo_pw + '\n')
            stdin.flush()
        stdin.channel.shutdown_write()
        out, err = stdout.read(), stderr.read()
        code = stdout.channel.recv_exit_status()
        if code < 0:
            raise EOFError('соединение прервано')
        if check and code:
            sys.exit(f'Команда на сервере завершилась с кодом {code}:\n'
                     + (out + err).decode('utf-8', 'replace')[-2000:])
        return code, out if raw else out.decode('utf-8', 'replace')

    def setup_sudo(self):
        self.sudo_free = self.run('sudo -n true 2>/dev/null', check=False)[0] == 0
        if not self.sudo_free:
            self.sudo_pw = self.pw or getpass.getpass('Пароль sudo на сервере: ')
            if self.run('true', root=True, check=False)[0]:
                sys.exit('sudo не принял пароль, или у пользователя нет прав sudo.')

    def put(self, data, path, label):
        def progress(done, total):
            print(f'\r  {label}: {done * 100 // max(total, 1)}%', end='', flush=True)

        with self.cli.open_sftp() as sftp:
            sftp.putfo(io.BytesIO(data), path, file_size=len(data), callback=progress)
        print()

    def busy_sessions(self):
        return self.run(
            'who; for s in $(loginctl list-sessions --no-legend | awk \'{print $1}\'); do '
            'case "$(loginctl show-session $s -p Class --value) $(loginctl show-session $s -p Type --value)" in '
            '"user x11"|"user wayland"|"user mir") '
            'echo "графический сеанс: $(loginctl show-session $s -p Name --value)";; esac; done',
            check=False)[1].strip()

    def installing(self):
        return self.run(f'systemctl is-active {UNIT}', check=False)[1].strip() in ('active', 'activating')

    def boot_id(self):
        return self.run('cat /proc/sys/kernel/random/boot_id')[1].strip()

    def install(self, base):
        """Запускает установку службой и показывает журнал. Возвращает код выхода server.sh."""
        log, rc = shlex.quote(f'{base}/install.log'), shlex.quote(f'{base}/rc')
        if self.installing():
            print('Установка на сервере уже идёт — подключаюсь к её журналу.')
            offset = max(int(self.run(f'stat -c %s {log}')[1]) - 3000, 0)
        else:
            self.run(f'rm -f {rc}; touch {log}; systemctl reset-failed {UNIT} 2>/dev/null; true', root=True)
            offset = int(self.run(f'stat -c %s {log}')[1])
            self.run(f'systemd-run --unit={UNIT} /bin/sh {shlex.quote(base + "/run.sh")} '
                     f'{shlex.quote(self.user)}', root=True)
        decoder = codecs.getincrementaldecoder('utf-8')('replace')
        failures = 0
        while True:
            try:
                code = self.run(f'cat {rc} 2>/dev/null', check=False)[1].strip()
                chunk = self.run(f'tail -c +{offset + 1} {log}', raw=True)[1]
                unit = self.run(f'systemctl is-active {UNIT}', check=False)[1].strip()
                if not code and unit not in ('active', 'activating'):
                    if not self.run(f'cat {rc} 2>/dev/null', check=False)[1].strip():
                        sys.exit(f'Процесс установки прерван. Журнал на сервере: {base}/install.log')
                failures = 0
            except self.lost:
                failures += 1
                if failures > 240:
                    sys.exit('Связи нет больше часа. Установка на сервере идёт сама; запустите скрипт позже.')
                print('[связь прервалась; установка на сервере продолжается, переподключаюсь]')
                time.sleep(15)
                try:
                    self.open()
                except self.lost:
                    pass
                continue
            offset += len(chunk)
            sys.stdout.write(decoder.decode(chunk))
            sys.stdout.flush()
            if code:
                return int(code)
            time.sleep(10)

    def reboot(self, force):
        busy = self.busy_sessions()
        if busy and not force and ask(f'На сервере есть сеансы:\n{busy}\nПерезагрузить? [y/N]').lower() not in YES:
            sys.exit('Остановлено перед перезагрузкой. Запустите скрипт снова, когда сеансы закроются.')
        before = self.boot_id()
        print('\nПерезагружаю сервер. Это может занять до 20–30 минут…')
        try:
            self.run('systemctl reboot', root=True, check=False)
        except self.lost:
            pass
        deadline = time.time() + 45 * 60
        while time.time() < deadline:
            time.sleep(20)
            try:
                self.open()
                if self.boot_id() != before:
                    print('Сервер поднялся, продолжаю.')
                    return
            except self.lost:
                pass
        sys.exit('Сервер не вернулся за 45 минут. Проверьте консоль или IPMI; после этого запустите скрипт снова.')


def arguments():
    p = argparse.ArgumentParser(description='Установка МК «Континент» 4.2.1 на Astra Linux SE 1.7.3 по SSH.')
    p.add_argument('--host', help='адрес сервера')
    p.add_argument('--port', type=int, help='SSH-порт')
    p.add_argument('--user', help='пользователь с sudo, под которым будет работать МК')
    p.add_argument('--key', help='закрытый SSH-ключ; пустая строка — вход по паролю')
    p.add_argument('--iso', help='ISO комплекса 4.2.1 (…-release-win.iso)')
    p.add_argument('--sobol', help='драйвер «Соболя»: .deb, каталог или ISO диска')
    p.add_argument('--cus', help='адрес ЦУС — для ярлыка веб-мониторинга')
    p.add_argument('--no-rdp', action='store_true', help='не ставить xrdp')
    p.add_argument('--rdp-unlock', action='store_true',
                   help='снимать блокировку экрана при переподключении по RDP (послабление)')
    p.add_argument('--check', action='store_true', help='только проверить сервер')
    p.add_argument('--force', action='store_true', help='не проверять версию Astra и уровень целостности')
    p.add_argument('--force-reboot', action='store_true', help='перезагружать, даже если есть сеансы')
    return p.parse_args()


def upload_scripts(server, a, base):
    settings = {'WITH_RDP': int(not a.no_rdp), 'RDP_UNLOCK': int(a.rdp_unlock),
                'CUS': a.cus or '', 'FORCE': int(a.force)}
    server.put(read_file(os.path.join(HERE, 'server.sh')).replace(b'\r\n', b'\n'), f'{base}/server.sh', 'server.sh')
    server.put(''.join(f'{k}={shlex.quote(str(v))}\n' for k, v in settings.items()).encode(),
               f'{base}/settings.env', 'settings.env')
    server.put(LAUNCHER, f'{base}/run.sh', 'run.sh')


def upload_files(server, a, base, probe):
    """Берёт из ISO и диска «Соболя» только то, чего ещё нет на сервере, и копирует."""
    qbase = shlex.quote(base)
    state = dict(line.split('=', 1) for line in server.run(probe, root=True)[1].split() if '=' in line)
    need_sobol = state['sobol'] == '0' and (state['board'] == '1' or bool(a.sobol))
    if (state['csp'] == '0' or need_sobol) and not a.force_reboot:
        busy = server.busy_sessions()
        if busy:
            if ask(f'Во время установки сервер будет перезагружаться, а на нём есть сеансы:\n{busy}\n'
                   'Продолжить? [y/N]').lower() not in YES:
                sys.exit('Отменено. Запустите скрипт, когда сеансы закроются.')
            a.force_reboot = True

    payload = {}
    if '0' in (state['csp'], state['mk'], state['vcrt']):
        path = a.iso or find_local(ISO_NAMES) or ask('Путь к ISO Континента 4.2.1 (…-release-win.iso):')
        path = path.strip('"\'')
        if not os.path.isfile(path):
            sys.exit(f'Нет файла ISO: {path}')
        print(f'Беру файлы из {path}')
        payload.update(iso_payload(path, state))
    if need_sobol:
        path = a.sobol or find_local(SOBOL_NAMES) or ask('Драйвер «Соболя» (.deb, каталог или ISO диска):')
        path = path.strip('"\'')
        if not os.path.exists(path):
            sys.exit('В сервере плата «Соболь»: без пакета драйвера продолжать нельзя (--sobol).')
        name, data = sobol_package(path)
        payload[name] = data
    if not payload:
        return
    # пакеты от другой версии ISO или драйвера не должны попасть в установку
    old = server.run(f'cd {qbase} && ls debs/*.deb sobol_*.deb 2>/dev/null', check=False)[1].split()
    stale = [n for n in old if n not in payload
             and (state['csp'] == '0' if n.startswith('debs/') else need_sobol)]
    if stale:
        server.run(f'cd {qbase} && rm -f -- ' + ' '.join(map(shlex.quote, stale)), root=True)

    names = ' '.join(map(shlex.quote, payload))
    listed = server.run(f'cd {qbase} && sha256sum {names} 2>/dev/null', check=False)[1]
    have = {line[66:]: line[:64] for line in listed.splitlines()}
    print('Копирую на сервер:')
    for name, data in payload.items():
        if have.get(name) != hashlib.sha256(data).hexdigest():
            server.put(data, f'{base}/{name}', name)


def main():
    sys.stdout.reconfigure(errors='replace')
    a = arguments()
    if a.cus and not re.fullmatch(r'[\w.:\[\]-]+', a.cus):
        sys.exit('--cus: ожидается IP-адрес или имя ЦУС')
    paramiko = load_paramiko()

    host = a.host or ask('Адрес сервера:')
    port = a.port or int(ask('SSH-порт [22]:', '22'))
    user = a.user or ask('Пользователь на сервере (с sudo):')
    key = a.key if a.key is not None else ask('Путь к закрытому SSH-ключу (Enter — вход по паролю):')
    key = os.path.expanduser(key.strip('"\''))
    if key and not os.path.isfile(key):
        sys.exit(f'Нет файла ключа: {key}')
    pw = None if key else getpass.getpass('Пароль: ')

    server = Remote(paramiko, host, port, user, key, pw)
    try:
        server.open()
    except paramiko.AuthenticationException:
        sys.exit('Сервер не принял пароль или ключ.')
    except paramiko.BadHostKeyException as e:
        sys.exit(f'Ключ сервера не совпадает с known_hosts: {e}\nЕсли сервер переустанавливали: ssh-keygen -R <адрес>')
    except server.lost as e:
        sys.exit(f'Не удалось подключиться (проверьте адрес, порт, VPN и ключ): {e}')
    server.setup_sudo()
    base = server.run('printf %s "$HOME"')[1] + '/' + REMOTE_DIR
    qbase = shlex.quote(base)
    server.run(f'mkdir -p {qbase}/debs {qbase}/ms')
    server.run(f'chown -R {shlex.quote(user)}: {qbase}', root=True)

    command = f'bash {qbase}/server.sh %s {shlex.quote(user)}'
    running = server.installing()
    if not running:     # bash читает server.sh по ходу выполнения — во время установки файлы не трогаем
        upload_scripts(server, a, base)

    if a.check:
        code, out = server.run(command % 'check', root=True, check=False)
        print(out)
        return code

    out = server.run('pdp-id 2>/dev/null; cat /proc/cmdline')[1]
    level = re.search(r'(?:ILevel=|целостности:\s*)(\d+)', out)
    top = re.search(r'parsec\.max_ilev=(\d+)', out)
    if level and top and int(level[1]) < int(top[1]) and not a.force:
        sys.exit(f'Уровень целостности сеанса {level[1]} ниже максимального {top[1]}.\n'
                 'Подключитесь администратором, созданным при установке ОС (README, раздел 2).')

    if not running:
        upload_files(server, a, base, command % 'probe')

    for _ in range(4):
        code = server.install(base)
        if code == 0:
            break
        if code != 10:
            sys.exit(f'\nУстановка остановилась (код {code}). Журнал на сервере: {base}/install.log\n'
                     'Устраните причину и запустите скрипт снова — сделанные шаги пропускаются.')
        server.reboot(a.force_reboot)
    else:
        sys.exit('Слишком много перезагрузок — разберитесь по журналу.')

    print(f'\nГотово.\n  RDP: {host}, порт 3389 (не открывайте его в интернет), пользователь {user}\n'
          '  На рабочем столе — ярлык «Континент — Менеджер конфигурации».\n'
          '  МК подключается к ЦУС по TCP 444.')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit('\nПрервано. Уже запущенная на сервере установка продолжается; повторный запуск подключится к ней.')
