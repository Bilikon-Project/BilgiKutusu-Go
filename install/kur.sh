#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"
APP_DIR=/opt/bilgikutusu-go
CONTENT_DIR=/srv/bilgikutusu-go/icerik
CONFIG_DIR=/etc/bilgikutusu-go
UNIT=/etc/systemd/system/bilgikutusu-go.service
if [[ ${EUID} -ne 0 ]]; then echo 'sudo bash install/kur.sh ile çalıştırın.' >&2; exit 1; fi
for program in python3 systemctl runuser useradd install; do
  command -v "$program" >/dev/null || { echo "Gerekli komut yok: $program" >&2; exit 1; }
done
[[ -d /run/systemd/system ]] || { echo 'Bu kurulum systemd kullanan Linux içindir.' >&2; exit 1; }
for target in "$APP_DIR" "$CONFIG_DIR" "$UNIT" /srv/bilgikutusu-go; do
  if [[ -e "$target" || -L "$target" ]]; then
    echo "Kurulum durdu: $target zaten var. Önce docs/KURULUM.md dosyasını okuyun." >&2
    exit 1
  fi
done
python3 - <<'PY'
import socket, sys
if sys.version_info < (3, 9): raise SystemExit('Python 3.9 veya yenisi gerekli.')
with socket.socket() as sock:
    try: sock.bind(('0.0.0.0', 8090))
    except OSError: raise SystemExit('8090 portu kullanımda. Mevcut hizmet durdurulmadı.')
PY
if id bilgikutusu-go >/dev/null 2>&1; then
  echo 'bilgikutusu-go kullanıcısı zaten var. Elle inceleme gerekli; kurulum durdu.' >&2
  exit 1
fi
# Geri alma yalnızca bu denemede ayrılan yolları kullanır.
made_app=0 made_config=0 made_content=0 made_unit=0 made_user=0 tried_service=0
rollback() {
  local result=$?
  trap - EXIT
  if (( result == 0 )); then return; fi
  echo 'Kurulum tamamlanamadı. Bu denemenin bıraktığı dosyalar geri alınıyor.' >&2
  if (( tried_service )) && ! systemctl disable --now bilgikutusu-go.service; then
    echo 'Hizmet güvenle durdurulamadı. Dosyalar korundu; yönetici incelemesi gerekli.' >&2
    exit "$result"
  fi
  if (( made_unit )); then
    rm -f -- "$UNIT"
    systemctl daemon-reload || true
  fi
  if (( made_app )); then
    rm -f -- "$APP_DIR/app.py" "$APP_DIR/LICENSE"
    for name in index.html style.css app.js favicon.svg; do rm -f -- "$APP_DIR/web/$name"; done
    rmdir -- "$APP_DIR/web" "$APP_DIR" 2>/dev/null || true
  fi
  if (( made_config )); then
    rm -f -- "$CONFIG_DIR/config.json"
    rmdir -- "$CONFIG_DIR" 2>/dev/null || true
  fi
  if (( made_content )); then
    if cmp -s -- "$SOURCE_DIR/content/Belgeler/Baslangic.txt" "$CONTENT_DIR/Belgeler/Baslangic.txt"; then
      rm -f -- "$CONTENT_DIR/Belgeler/Baslangic.txt"
    fi
    rmdir -- "$CONTENT_DIR/Belgeler" "$CONTENT_DIR/Kitaplar" "$CONTENT_DIR/Gorseller" "$CONTENT_DIR" "${CONTENT_DIR%/*}" 2>/dev/null || true
  fi
  if (( made_user )); then userdel bilgikutusu-go || true; fi
  exit "$result"
}
for source in app/app.py LICENSE app/web/index.html app/web/style.css app/web/app.js app/web/favicon.svg content/Belgeler/Baslangic.txt install/bilgikutusu-go.service; do
  [[ -r "$SOURCE_DIR/$source" && -f "$SOURCE_DIR/$source" ]] || { echo "Kurulum dosyası eksik: $source" >&2; exit 1; }
done
trap rollback EXIT
useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin bilgikutusu-go
made_user=1
mkdir -m 0755 -- "$APP_DIR"; made_app=1
mkdir -m 0755 -- "$CONFIG_DIR"; made_config=1
mkdir -m 0755 -- "${CONTENT_DIR%/*}"; made_content=1
install -d -m 0755 "$APP_DIR/web" "$CONFIG_DIR" "$CONTENT_DIR/Belgeler" "$CONTENT_DIR/Kitaplar" "$CONTENT_DIR/Gorseller"
install -m 0644 "$SOURCE_DIR/app/app.py" "$SOURCE_DIR/LICENSE" "$APP_DIR/"
for name in index.html style.css app.js favicon.svg; do install -m 0644 "$SOURCE_DIR/app/web/$name" "$APP_DIR/web/"; done
install -m 0644 "$SOURCE_DIR/content/Belgeler/Baslangic.txt" "$CONTENT_DIR/Belgeler/"
python3 - "$CONFIG_DIR/config.json" "$CONTENT_DIR" <<'PY'
import json, sys
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps({
    'host': '0.0.0.0', 'port': 8090, 'content_dir': sys.argv[2],
    'max_clients': 8, 'max_entries': 2000
}, ensure_ascii=False, indent=2)+'\n')
PY
chmod 0644 "$CONFIG_DIR/config.json"
(set -o noclobber; cat "$SOURCE_DIR/install/bilgikutusu-go.service" > "$UNIT")
made_unit=1
chmod 0644 "$UNIT"
runuser -u bilgikutusu-go -- python3 "$APP_DIR/app.py" --config "$CONFIG_DIR/config.json" --check
systemctl daemon-reload
tried_service=1
systemctl enable --now bilgikutusu-go.service
python3 - <<'PY'
import json, time, urllib.request
for attempt in range(20):
    try:
        with urllib.request.urlopen('http://127.0.0.1:8090/api/health', timeout=2) as response:
            assert json.load(response)['ok']
        print('BilgiKutusu Go çalışıyor. Port: 8090')
        break
    except Exception:
        if attempt == 19: raise SystemExit('Hizmet doğrulanamadı. sudo journalctl -u bilgikutusu-go -n 30 komutunu çalıştırın.')
        time.sleep(.25)
PY
echo "İçerik klasörü: $CONTENT_DIR"
echo 'Cihazın IP adreslerini hostname -I komutuyla görebilirsiniz.'
echo 'Mevcut Wi-Fi, nginx, Kiwix ve depolama ayarları değiştirilmedi.'
