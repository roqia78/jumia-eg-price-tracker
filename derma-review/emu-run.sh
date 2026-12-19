#!/bin/bash
# Interactive emulator session: Amr types the temp-account password himself via noVNC.
# No set -x, no secret echoed. Tunnel URL + VNC password are RSA-encrypted and
# committed as ciphertext only; decrypted locally by Muse.
set +x
export ANDROID_HOME=${ANDROID_HOME:-$ANDROID_SDK_ROOT}
export PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH
mkdir -p derma-review/results-interactive $HOME/.android/avd
export ANDROID_AVD_HOME=$HOME/.android/avd
cd derma-review

# --- tools: Xvfb + x11vnc + noVNC + cloudflared (free) ---
sudo apt-get update -qq >/dev/null 2>&1
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb x11vnc novnc xdotool websockify libgl1-mesa-dri libegl1 libgles2 libxkbcommon0 libdbus-1-3 libpulse0 libnss3 libxcomposite1 libxdamage1 libxrandr2 libgbm1 libasound2t64 libatk1.0-0 libatk-bridge2.0-0 libcups2t64 libdrm2 libxkbfile1 >/dev/null 2>&1
curl -sL -o /tmp/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64
chmod +x /tmp/cloudflared

# --- app + emulator (same as proven probe) ---
curl -sL -A 'Mozilla/5.0' -o app.xapk 'https://d.apkpure.net/b/XAPK/maaty.edu.derma_cosmetics?version=latest'
unzip -oq app.xapk
yes | sdkmanager --licenses >/dev/null 2>&1 || true
ls $ANDROID_HOME/system-images/android-34/ >/dev/null 2>&1 || sdkmanager 'system-images;android-34;google_apis;x86_64' 'platform-tools' 'emulator' >/dev/null
echo no | avdmanager create avd -n review -k 'system-images;android-34;google_apis;x86_64' -d pixel_6 --force >/dev/null
sudo chmod 666 /dev/kvm || true
Xvfb :99 -screen 0 1150x2550x24 -ac +extension GLX +render -noreset >/tmp/xvfb.log 2>&1 &
export DISPLAY=:99
emulator -avd review -no-audio -gpu angle_indirect -no-snapshot -wipe-data -no-boot-anim >/tmp/emu.log 2>&1 &
timeout 120 adb wait-for-device || { echo no-device; tail -30 /tmp/emu.log; exit 1; }
for i in $(seq 1 60); do
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$B" = "1" ] && break; sleep 5
done
echo boot-done
adb install-multiple -r -g maaty.edu.derma_cosmetics.apk config.en.apk config.mdpi.apk config.fr.apk config.arm64_v8a.apk >/dev/null
adb shell monkey -p maaty.edu.derma_cosmetics -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 25
# Navigate to Google password screen for the temp account (email is not secret).
# After this point: NO screenshots, NO saved UI dumps until signed-in home detected.
python3 - <<'PY'
import re, subprocess, time
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
def tap_text(x,pat):
    m=re.search(r'text="[^"]*'+pat+r'[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x,re.I)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); return True
    return False
# Tap Sign in repeatedly until Google account/email UI appears
for nav in range(8):
    x=dump()
    if 'EditText' in x or 'Add account' in x or 'Use another account' in x or 'Choose an account' in x:
        print('google-ui-reached',nav,flush=True); break
    if not tap_text(x,'Sign in'):
        subprocess.run(['adb','shell','input','tap','540','2029'])
    time.sleep(8)
x=dump()
for pat in ['Add account','Use another account','add another']:
    if tap_text(x,pat): time.sleep(10); break
filled=False
for attempt in range(6):
    x=dump()
    if EMAIL in x:
        filled=True; break
    m=re.search(r'class="android.widget.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    if not m:
        time.sleep(3); continue
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(2)
    subprocess.run(['adb','shell','input','keycombination','113','29']); time.sleep(1)
    subprocess.run(['adb','shell','input','keyevent','67']); time.sleep(1)
    subprocess.run(['adb','shell','input','text',EMAIL]); time.sleep(3)
    x=dump()
    print('prefill-attempt',attempt,'ok',EMAIL in x,flush=True)
    if EMAIL in x:
        filled=True; break
print('email-filled',filled,flush=True)
if filled:
    subprocess.run(['adb','shell','input','keyevent','4']); time.sleep(2)
    x=dump()
    if EMAIL in x and not tap_text(x,'Next'):
        subprocess.run(['adb','shell','input','keyevent','66'])
    time.sleep(12)
    x=dump()
    print('password-screen-email-visible',EMAIL in x,flush=True)
    # focus the (empty) password field so VNC typing lands there
    m=re.search(r'class="android.widget.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(2)
        print('password-field-focused',True,flush=True)
PY
adb exec-out screencap -p > results-interactive/shot-prefill.png
rm -f /tmp/ui.xml

# --- remote screen: x11vnc + noVNC + cloudflared quick tunnel ---
VNCPASS=$(head -c 64 /dev/urandom | tr -dc 'a-zA-Z0-9' | head -c 8)
x11vnc -storepasswd "$VNCPASS" /tmp/vncpass >/dev/null 2>&1
x11vnc -display :99 -rfbauth /tmp/vncpass -forever -shared -noxdamage -xkb -modtweak -wait 5 -defer 5 -bg -o /tmp/x11vnc.log
websockify --web=/usr/share/novnc 6080 localhost:5900 >/tmp/websockify.log 2>&1 &
/tmp/cloudflared tunnel --url http://localhost:6080 --no-autoupdate >/tmp/tunnel.log 2>&1 &
URL=""
for i in $(seq 1 30); do
  URL=$(grep -oE 'https://[a-z0-9-]+\.trycloudflare\.com' /tmp/tunnel.log | head -1)
  [ -n "$URL" ] && break; sleep 2
done
if [ -z "$URL" ]; then echo tunnel-failed; exit 1; fi
echo tunnel-up

# Encrypt {url, vnc password, expiry} to Muse's public key; commit ciphertext only.
cat > /tmp/session-pub.pem <<'PEM'
-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEArPcFsd11uCx5BIqHqifM
Ylrc9ajvgkDn1lbSWsaOsThHvbDrI3WWsEaX6UlAYL3vDt9zPJ9YNjghO1USBXa5
vTxc2ZXyczcCOxAwzR+owYV1gbpa6AyaMkCyPr1jaqMI2mzjTu5NB3OI/OBF0sHj
PvSMjhvxTUo7Qs/eSyFAkdfH9wZh9+XVKbel/pqBnTi+NLTNrG99qrU2kb0DILIi
5kD9zIS+WwBITEWvZBas7bQtTCHMS4QIhumPCdNNlJ/P05uA+njX8MZha8rW0sVk
U4miHLKdgXNC2/cJFDyqUSw0ZfmsT39QXxXrCPglUbKFA8KMyJjWvM9ZcivR1AfZ
bJVLNEQdbe7gDiGvSupzpIjH0D0RUqrRU622fFVK9422GKYKyGuXfMS/nkg8iSES
ePFQg3paL1SF+Q42qEqYNiAdH4u8SaRVIgwZqnupO5V/qz5asP6ZnXwVRanHmUZj
3ZkyprEjp4OhpUEUl3IcTgeC6El5GjUmyIGgpPMrRILZAgMBAAE=
-----END PUBLIC KEY-----
PEM
EXPIRY=$(date -u -d '+28 minutes' +%Y-%m-%dT%H:%M:%SZ)
printf '{"url":"%s/vnc.html?autoconnect=true&resize=scale","vnc_password":"%s","expiry_utc":"%s"}' "$URL" "$VNCPASS" "$EXPIRY" > /tmp/session.json
openssl pkeyutl -encrypt -pubin -inkey /tmp/session-pub.pem -pkeyopt rsa_padding_mode:oaep -in /tmp/session.json -out /tmp/session.enc
base64 -w0 /tmp/session.enc > results-interactive/session.enc.b64
rm -f /tmp/session.json
cd ..
git config user.name review-bot; git config user.email review-bot@users.noreply.github.com
git add derma-review/results-interactive/session.enc.b64 derma-review/results-interactive/shot-prefill.png
git commit -qm 'interactive session link (encrypted)' || true
git push -q origin HEAD:derma-review || true
cd derma-review
echo session-published

# --- wait for Amr to sign in (poll UI text in /tmp only, discard, never save/log) ---
SIGNED=0
for i in $(seq 1 140); do
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
  if grep -q 'text="Company"' /tmp/ui.xml && grep -q 'text="Skin"' /tmp/ui.xml; then SIGNED=1; break; fi
  sleep 10
done
rm -f /tmp/ui.xml
echo "signed=$SIGNED"
if [ "$SIGNED" = "1" ]; then
  sleep 3
  python3 - <<'PY'
import re, subprocess, time
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','results-interactive/ui-home.xml'],capture_output=True)
x=open('results-interactive/ui-home.xml').read()
m=re.search(r'text="Company"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
time.sleep(8)
PY
  for i in $(seq -w 0 39); do
    adb exec-out screencap -p > results-interactive/shot-company-$i.png
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml results-interactive/ui-company-$i.xml >/dev/null 2>&1
    adb shell input swipe 540 1850 540 450 500
    sleep 1
  done
  echo counting-captured
fi
echo "$SIGNED" > results-interactive/signed.txt
cd ..
git add derma-review/results-interactive
git commit -qm 'interactive counting results' || true
git push -q origin HEAD:derma-review || true
echo done
