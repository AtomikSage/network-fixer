@echo off
rem Network fixer - DNS + IPv6 (web version). All UI text lives in the Python part.
rem IMPORTANT: this cmd section must stay pure ASCII (cmd misparses UTF-8 Cyrillic).
title Network Fix - DNS + IPv6

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting administrator rights...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    if errorlevel 1 (
        echo.
        echo ERROR: could not get administrator rights. UAC was probably declined.
        pause
    )
    exit /b
)
cd /d "%~dp0"

set "APP=%TEMP%\network_fixer_app.py"

powershell -NoProfile -Command "$l=[IO.File]::ReadAllLines('%~f0',[Text.Encoding]::UTF8); $mk1=':::'+'PY_BEGIN'+':::'; $mk2=':::'+'PY_END'+':::'; $a=[Array]::IndexOf($l,$mk1); $b=[Array]::IndexOf($l,$mk2); [IO.File]::WriteAllText('%APP%', ($l[($a+1)..($b-1)] -join [Environment]::NewLine), (New-Object Text.UTF8Encoding($false)))"

if not exist "%APP%" (
    echo.
    echo ERROR: failed to extract embedded Python code to %APP%
    pause
    exit /b
)

start "" /min powershell -NoProfile -WindowStyle Hidden -Command "for($i=0;$i -lt 60;$i++){try{$c=New-Object Net.Sockets.TcpClient('127.0.0.1',5000);$c.Close();break}catch{Start-Sleep -Milliseconds 500}}; Start-Process 'http://localhost:5000'"

python "%APP%"
if errorlevel 1 (
    echo.
    echo ERROR: server exited with an error.
    echo Possible reasons: port 5000 is already in use, or Python was not found.
    echo See the message above for details.
)
pause
exit /b

:::PY_BEGIN:::
# -*- coding: utf-8 -*-
"""
Исправление сети - DNS + IPv6 (веб-версия)
Запуск: Исправление_сети.bat (права администратора запросятся автоматически)
Открыть: http://localhost:5000
"""
import json
import subprocess
import ctypes
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 5000


def run_ps(cmd):
    """Запуск PowerShell-команды, возвращает (ok, output)."""
    r = subprocess.run(
        ["powershell", "-NoProfile", "-Command", cmd],
        capture_output=True, text=True, encoding="cp866", errors="replace"
    )
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def run_cmd(args):
    r = subprocess.run(args, capture_output=True, text=True,
                       encoding="cp866", errors="replace")
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def is_admin():
    try:
        return bool(ctypes.windll.shell32.IsUserAnAdmin())
    except Exception:
        return False


def get_active_adapter():
    ok, out = run_ps(
        "(Get-NetAdapter | Where-Object {$_.Status -eq 'Up'} | "
        "Sort-Object -Property ifIndex | Select-Object -First 1 -ExpandProperty Name)"
    )
    return out.strip().splitlines()[0].strip() if ok and out.strip() else None


def get_status():
    adapter = get_active_adapter()
    status = {"admin": is_admin(), "adapter": adapter,
              "dns": [], "ipv6_enabled": None}
    if not adapter:
        return status

    ok, out = run_ps(
        f"(Get-DnsClientServerAddress -InterfaceAlias '{adapter}' "
        "-AddressFamily IPv4).ServerAddresses -join ', '"
    )
    if ok and out.strip():
        status["dns"] = [s.strip() for s in out.split(",") if s.strip()]

    ok, out = run_ps(
        f"(Get-NetAdapterBinding -Name '{adapter}' -ComponentID ms_tcpip6).Enabled"
    )
    if ok and out.strip():
        status["ipv6_enabled"] = out.strip().lower() == "true"
    return status


def apply_fix():
    logs = []
    adapter = get_active_adapter()
    if not adapter:
        return {"ok": False, "logs": ["Не найден активный сетевой адаптер. Откройте ncpa.cpl и проверьте подключение."]}

    logs.append(f"Активный адаптер: {adapter}")

    ok, out = run_ps(f"Disable-NetAdapterBinding -Name '{adapter}' -ComponentID ms_tcpip6 -Confirm:$false")
    logs.append("Отключение IPv6: " + ("готово" if ok else f"ошибка: {out}"))

    ok1, out1 = run_cmd(["netsh", "interface", "ip", "set", "dns", f"name={adapter}", "source=static", "address=1.1.1.1"])
    ok2, out2 = run_cmd(["netsh", "interface", "ip", "add", "dns", f"name={adapter}", "address=8.8.8.8", "index=2"])
    run_cmd(["ipconfig", "/flushdns"])
    logs.append("Установка DNS (1.1.1.1 / 8.8.8.8): " + ("готово" if ok1 and ok2 else f"ошибка: {out1 or out2}"))
    logs.append("Кэш DNS очищен.")

    return {"ok": ok and ok1 and ok2, "logs": logs}


def revert_fix():
    logs = []
    adapter = get_active_adapter()
    if not adapter:
        return {"ok": False, "logs": ["Не найден активный сетевой адаптер."]}

    logs.append(f"Активный адаптер: {adapter}")

    ok, out = run_ps(f"Enable-NetAdapterBinding -Name '{adapter}' -ComponentID ms_tcpip6 -Confirm:$false")
    logs.append("Включение IPv6: " + ("готово" if ok else f"ошибка: {out}"))

    ok2, out2 = run_cmd(["netsh", "interface", "ip", "set", "dns", f"name={adapter}", "source=dhcp"])
    run_cmd(["ipconfig", "/flushdns"])
    logs.append("Возврат DNS на автомат (DHCP): " + ("готово" if ok2 else f"ошибка: {out2}"))
    logs.append("Кэш DNS очищен.")

    return {"ok": ok and ok2, "logs": logs}


INDEX_HTML = """<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Исправление сети — DNS + IPv6</title>
<style>
  * { margin:0; padding:0; box-sizing:border-box; font-family:'Segoe UI',system-ui,sans-serif; }
  body {
    min-height:100vh; display:flex; align-items:center; justify-content:center;
    background: radial-gradient(1200px 600px at 20% 10%, #1b2a4a 0%, #0d1117 55%);
    color:#e6edf3; padding:24px;
  }
  .card {
    position:relative; width:100%; max-width:640px; background:rgba(22,27,34,.85);
    border:1px solid #30363d; border-radius:16px; padding:32px;
    box-shadow:0 20px 60px rgba(0,0,0,.5); backdrop-filter:blur(8px);
  }
  h1 { font-size:24px; margin-bottom:4px; color:#79c0ff; padding-right:110px; }
  .sub { color:#8b949e; font-size:14px; margin-bottom:24px; }
  .lang { position:absolute; top:24px; right:24px; display:flex; gap:6px; }
  .lang button {
    flex:none; padding:4px 12px; font-size:13px; font-weight:600;
    background:#21262d; border:1px solid #30363d; color:#8b949e; border-radius:6px;
  }
  .lang button:hover { color:#e6edf3; border-color:#58a6ff; }
  .lang button.active { background:#1f6feb; border-color:#1f6feb; color:#fff; }
  .status {
    display:grid; grid-template-columns:1fr 1fr; gap:12px; margin-bottom:24px;
  }
  .stat {
    background:#0d1117; border:1px solid #21262d; border-radius:10px; padding:14px;
  }
  .stat .label { font-size:12px; color:#8b949e; text-transform:uppercase; letter-spacing:.5px; }
  .stat .value { font-size:16px; margin-top:6px; font-weight:600; }
  .badge { display:inline-block; padding:2px 10px; border-radius:999px; font-size:13px; }
  .badge.ok { background:rgba(46,160,67,.2); color:#3fb950; }
  .badge.warn { background:rgba(210,153,34,.2); color:#d29922; }
  .badge.err { background:rgba(248,81,73,.2); color:#f85149; }
  .actions { display:flex; gap:12px; margin-bottom:20px; }
  button {
    flex:1; padding:14px 18px; border:none; border-radius:10px; font-size:15px;
    font-weight:600; cursor:pointer; transition:.15s; color:#fff;
  }
  button:disabled { opacity:.5; cursor:not-allowed; }
  .btn-apply { background:linear-gradient(135deg,#1f6feb,#388bfd); }
  .btn-apply:hover:not(:disabled) { background:linear-gradient(135deg,#388bfd,#58a6ff); }
  .btn-revert { background:#21262d; border:1px solid #30363d; color:#c9d1d9; }
  .btn-revert:hover:not(:disabled) { background:#30363d; }
  .log {
    background:#0d1117; border:1px solid #21262d; border-radius:10px;
    padding:14px; font-family:Consolas,monospace; font-size:13px;
    max-height:220px; overflow-y:auto; white-space:pre-wrap; color:#8b949e;
  }
  .log .ok { color:#3fb950; } .log .err { color:#f85149; } .log .info { color:#79c0ff; }
  .spinner { display:inline-block; width:14px; height:14px; border:2px solid #fff;
    border-top-color:transparent; border-radius:50%; animation:spin .7s linear infinite;
    vertical-align:-2px; margin-right:8px; }
  @keyframes spin { to { transform:rotate(360deg); } }
  .hint { margin-top:16px; font-size:13px; color:#8b949e; line-height:1.5; }
</style>
</head>
<body>
  <div class="card">
    <div class="lang">
      <button id="lang-ru" onclick="setLang('ru')">RU</button>
      <button id="lang-en" onclick="setLang('en')">EN</button>
    </div>
    <h1 data-i18n="title"></h1>
    <div class="sub" data-i18n="sub"></div>

    <div class="status" id="status">
      <div class="stat"><div class="label" data-i18n="adapter"></div><div class="value" id="st-adapter">…</div></div>
      <div class="stat"><div class="label" data-i18n="ipv6"></div><div class="value" id="st-ipv6">…</div></div>
      <div class="stat"><div class="label" data-i18n="dns"></div><div class="value" id="st-dns">…</div></div>
      <div class="stat"><div class="label" data-i18n="rights"></div><div class="value" id="st-admin">…</div></div>
    </div>

    <div class="actions">
      <button class="btn-apply" id="btn-apply" data-i18n="btnApply" onclick="doAction('apply')"></button>
      <button class="btn-revert" id="btn-revert" data-i18n="btnRevert" onclick="doAction('revert')"></button>
    </div>

    <div class="log" id="log" data-i18n="ready"></div>

    <div class="hint" data-i18n="hint"></div>
  </div>

<script>
const I18N = {
  ru: {
    title: '⚙️ Исправление сети',
    sub: 'DNS + IPv6 · веб-версия fix_network_dns.bat',
    adapter: 'Адаптер', ipv6: 'IPv6', dns: 'DNS-серверы', rights: 'Права',
    btnApply: '🚀 Исправить (DNS + откл. IPv6)',
    btnRevert: '↩️ Вернуть как было',
    ready: 'Готов к работе. Нажмите «Исправить».',
    running: 'Выполняется…',
    notFound: 'не найден',
    autoDhcp: 'авто (DHCP)',
    ipv6On: 'включён', ipv6Off: 'отключён',
    admin: 'администратор', noAdmin: 'нет прав!',
    okDone: '✔ Операция завершена успешно',
    errDone: '✖ Завершено с ошибками — проверьте права администратора',
    reqErr: 'Ошибка запроса: ',
    docTitle: 'Исправление сети — DNS + IPv6',
    hint: 'Режим 1 отключает IPv6 и ставит DNS 1.1.1.1 / 8.8.8.8. Режим 2 возвращает настройки по умолчанию. Для работы нужны права администратора — просто запустите <b>Исправление_сети.bat</b>, права запросятся автоматически.'
  },
  en: {
    title: '⚙️ Network Fix',
    sub: 'DNS + IPv6 · web version of fix_network_dns.bat',
    adapter: 'Adapter', ipv6: 'IPv6', dns: 'DNS servers', rights: 'Rights',
    btnApply: '🚀 Fix (DNS + disable IPv6)',
    btnRevert: '↩️ Revert changes',
    ready: 'Ready. Press "Fix" to start.',
    running: 'Working…',
    notFound: 'not found',
    autoDhcp: 'auto (DHCP)',
    ipv6On: 'enabled', ipv6Off: 'disabled',
    admin: 'administrator', noAdmin: 'no rights!',
    okDone: '✔ Operation completed successfully',
    errDone: '✖ Finished with errors — check administrator rights',
    reqErr: 'Request error: ',
    docTitle: 'Network Fix — DNS + IPv6',
    hint: 'Mode 1 disables IPv6 and sets DNS to 1.1.1.1 / 8.8.8.8. Mode 2 restores default settings. Administrator rights are required — just run <b>Исправление_сети.bat</b> and the rights will be requested automatically.'
  }
};

let lang = localStorage.getItem('lang') || 'ru';
let lastStatus = null;

function t(k) { return I18N[lang][k]; }

function applyLang() {
  document.querySelectorAll('[data-i18n]').forEach(el => { el.innerHTML = t(el.dataset.i18n); });
  document.getElementById('lang-ru').classList.toggle('active', lang === 'ru');
  document.getElementById('lang-en').classList.toggle('active', lang === 'en');
  document.title = t('docTitle');
  document.documentElement.lang = lang;
}

function setLang(l) {
  lang = l;
  localStorage.setItem('lang', l);
  applyLang();
  renderStatus();
}

function renderStatus() {
  if (!lastStatus) return;
  const s = lastStatus;
  document.getElementById('st-adapter').textContent = s.adapter || t('notFound');
  document.getElementById('st-ipv6').innerHTML = s.ipv6_enabled === null ? '—'
    : s.ipv6_enabled ? `<span class="badge ok">${t('ipv6On')}</span>` : `<span class="badge warn">${t('ipv6Off')}</span>`;
  document.getElementById('st-dns').textContent = s.dns.length ? s.dns.join(', ') : t('autoDhcp');
  document.getElementById('st-admin').innerHTML = s.admin
    ? `<span class="badge ok">${t('admin')}</span>` : `<span class="badge err">${t('noAdmin')}</span>`;
}

async function refresh() {
  try {
    lastStatus = await (await fetch('/api/status')).json();
    renderStatus();
  } catch(e) { console.error(e); }
}

function log(lines, ok) {
  const el = document.getElementById('log');
  el.innerHTML = lines.map(l => {
    let cls = 'info';
    if (/готово|очищен/i.test(l)) cls = 'ok';
    if (/ошибка|не найден/i.test(l)) cls = 'err';
    return `<div class="${cls}">${l}</div>`;
  }).join('') + (ok
    ? `<div class="ok" style="margin-top:8px">${t('okDone')}</div>`
    : `<div class="err" style="margin-top:8px">${t('errDone')}</div>`);
}

async function doAction(mode) {
  const b1 = document.getElementById('btn-apply'), b2 = document.getElementById('btn-revert');
  b1.disabled = b2.disabled = true;
  document.getElementById('log').innerHTML = `<span class="spinner"></span>${t('running')}`;
  try {
    const r = await (await fetch('/api/' + mode, {method:'POST'})).json();
    log(r.logs, r.ok);
  } catch(e) {
    log([t('reqErr') + e], false);
  }
  b1.disabled = b2.disabled = false;
  refresh();
}

applyLang();
refresh();
</script>
</body>
</html>
"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # тихий сервер

    def _json(self, obj, code=200):
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/api/status":
            self._json(get_status())
        else:
            body = INDEX_HTML.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    def do_POST(self):
        if self.path == "/api/apply":
            self._json(apply_fix())
        elif self.path == "/api/revert":
            self._json(revert_fix())
        else:
            self._json({"ok": False, "logs": ["Неизвестная команда"]}, 404)


if __name__ == "__main__":
    print("=" * 50)
    print("  Исправление сети - веб-версия")
    print(f"  Откройте: http://localhost:{PORT}")
    if not is_admin():
        print("  [!] Нет прав администратора — исправления не сработают.")
        print("      Запустите терминал от имени администратора.")
    print("=" * 50)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
:::PY_END:::
