#!/bin/bash
# Interactive emulator session: Amr types the temp-account password himself via noVNC.
# No set -x, no secret echoed. Tunnel URL + VNC password are RSA-encrypted and
# committed as ciphertext only; decrypted locally by Muse.
set +x
export ANDROID_HOME=${ANDROID_HOME:-$ANDROID_SDK_ROOT}
export PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH
rm -rf derma-review/results-auto; mkdir -p derma-review/results-auto $HOME/.android/avd
export ANDROID_AVD_HOME=$HOME/.android/avd
cd derma-review

# --- tools: Xvfb + x11vnc + noVNC + cloudflared (free) ---

# --- app + emulator (same as proven probe) ---
curl -sL -A 'Mozilla/5.0' -o app.xapk 'https://d.apkpure.net/b/XAPK/maaty.edu.derma_cosmetics?version=latest'
unzip -oq app.xapk
yes | sdkmanager --licenses >/dev/null 2>&1 || true
ls $ANDROID_HOME/system-images/android-34/ >/dev/null 2>&1 || sdkmanager 'system-images;android-34;google_apis;x86_64' 'platform-tools' 'emulator' >/dev/null
echo no | avdmanager create avd -n review -k 'system-images;android-34;google_apis;x86_64' -d pixel_6 --force >/dev/null
sudo chmod 666 /dev/kvm || true
emulator -avd review -no-window -no-audio -gpu angle_indirect -no-snapshot -wipe-data -no-boot-anim >/tmp/emu.log 2>&1 &
timeout 120 adb wait-for-device || { echo no-device; tail -30 /tmp/emu.log; exit 1; }
for i in $(seq 1 36); do
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$B" = "1" ] && break; sleep 5
done
echo boot-done
adb install-multiple -r -g maaty.edu.derma_cosmetics.apk config.en.apk config.mdpi.apk config.fr.apk config.arm64_v8a.apk >/dev/null
adb shell monkey -p maaty.edu.derma_cosmetics -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 18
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
subprocess.run(['adb','shell','input','tap','540','2029'])
for wait_i in range(36):
    time.sleep(5)
    x=dump()
    texts=re.findall(r'text="([^"]+)"',x)
    print('wait-screen',wait_i,texts[:12],flush=True)
    if 'Email or phone' in x or 'Add account' in x or 'Use another account' in x:
        break
    if 'Checking info' in x:
        continue
    tapped=False
    for pat in ['Skip','Not now',"Don't",'No thanks','Add account','Use another account']:
        if tap_text(x,pat):
            print('tapped',pat,file=sys.stderr,flush=True); tapped=True; break
    if tapped:
        continue
    if 'Sign in' in x and 'Derma' in x:
        subprocess.run(['adb','shell','input','tap','540','2029'])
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
PY
adb exec-out screencap -p > results-auto/shot-prefill.png
rm -f /tmp/ui.xml

# --- auto sign-in: ephemeral RSA keypair; Muse commits password ciphertext only ---
openssl genrsa -out /tmp/ci-key.pem 2048 >/dev/null 2>&1
openssl rsa -in /tmp/ci-key.pem -pubout -out results-auto/ci-pub.pem >/dev/null 2>&1
rm -f results-auto/pass.enc.b64
cd ..
git config user.name review-bot; git config user.email review-bot@users.noreply.github.com
git add derma-review/results-auto/ci-pub.pem derma-review/results-auto/shot-prefill.png
git commit -qm 'auto session pubkey' || true
git push -q origin HEAD:derma-review || true
cd derma-review
echo pubkey-published
# poll branch for ciphertext (max ~12 min)
for i in $(seq 1 36); do
  git -C .. fetch -q origin derma-review 2>/dev/null || true
  if git -C .. cat-file -e origin/derma-review:derma-review/results-auto/pass.enc.b64 2>/dev/null; then
    git -C .. show origin/derma-review:derma-review/results-auto/pass.enc.b64 > /tmp/pass.enc.b64
    break
  fi
  sleep 20
done
if [ ! -s /tmp/pass.enc.b64 ]; then echo no-ciphertext; echo 0 > results-auto/signed.txt; cd ..; git fetch -q origin derma-review || true; git reset -q --mixed origin/derma-review || true; git add -A derma-review/results-auto; git commit -qm 'auto no ciphertext' || true; git push -q origin HEAD:derma-review || true; exit 0; fi
base64 -d /tmp/pass.enc.b64 > /tmp/pass.enc
# decrypt to tmpfs file only, type it, shred; never echo/log/screenshot password screen
openssl pkeyutl -decrypt -inkey /tmp/ci-key.pem -pkeyopt rsa_padding_mode:oaep -in /tmp/pass.enc -out /tmp/pass.txt
python3 - <<'PY2'
import re, subprocess, time
pw=open('/tmp/pass.txt').read().strip()
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
x=dump()
m=re.search(r'password="true"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x) or re.search(r'class="android.widget.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(2)
# adb input text: escape shell specials; password charset restricted to [A-Za-z0-9._-] by generator
subprocess.run(['adb','shell','input','keycombination','113','29']); time.sleep(1)
subprocess.run(['adb','shell','input','keyevent','67']); time.sleep(1)
subprocess.run(['adb','shell','input','text',pw]); time.sleep(2)
subprocess.run(['adb','shell','input','keyevent','4']); time.sleep(2)
x=dump()
m=re.search(r'text="Next"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups()); subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
else:
    subprocess.run(['adb','shell','input','keyevent','66'])
print('password-submitted',flush=True)
PY2
shred -u /tmp/pass.txt /tmp/pass.enc /tmp/pass.enc.b64 /tmp/ci-key.pem 2>/dev/null || rm -f /tmp/pass.txt /tmp/pass.enc /tmp/pass.enc.b64 /tmp/ci-key.pem
rm -f /tmp/ui.xml

# --- wait signed-in home (poll UI text in /tmp only) ---
SIGNED=$(python3 - <<'PY3'
import re, subprocess, time, sys
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
def tap_text(x,pat):
    m=re.search(r'text="'+re.escape(pat)+r'"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); return True
    return False
signed=0
for i in range(42):
    x=dump()
    texts=re.findall(r'text="([^"]+)"',x)
    print('post-pass',i,texts[:14],file=sys.stderr,flush=True)
    if 'Company' in texts and 'Skin' in texts:
        signed=1; break
    if any('wrong password' in t.lower() or 'incorrect' in t.lower() for t in texts):
        print('password-rejected',file=sys.stderr,flush=True); break
    joined=' '.join(texts).lower()
    if any(k in joined for k in ["verify it's you","confirm it's you","couldn't sign you in","could not sign","try another way","get a verification code","enter the code","check your email","recovery email","verify your identity","2-step","two-step","security code","confirm your recovery","couldn't verify"]):
        print('verify-prompt',file=sys.stderr,flush=True); break
    tapped=False
    for pat in ['I agree','Accept','Continue','Get started','Allow','OK','Next','Skip','Not now']:
        if pat in texts and tap_text(x,pat):
            print('tapped',pat,file=sys.stderr,flush=True); tapped=True; break
    time.sleep(8 if tapped else 10)
print(signed)
PY3
)
SIGNED=$(echo "$SIGNED" | tail -1)
rm -f /tmp/ui.xml
echo "signed=$SIGNED"
if [ "$SIGNED" = "1" ]; then
  sleep 3
  adb exec-out screencap -p > results-auto/shot-home.png
  python3 - <<'PY'
import re, subprocess, time
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','results-auto/ui-home.xml'],capture_output=True)
x=open('results-auto/ui-home.xml').read()
m=re.search(r'text="Company"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
time.sleep(8)
PY
  for i in $(seq -w 0 39); do
    adb exec-out screencap -p > results-auto/shot-company-$i.png
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml results-auto/ui-company-$i.xml >/dev/null 2>&1
    adb shell input swipe 540 1850 540 450 500
    sleep 1
  done
  echo counting-captured
fi
echo "$SIGNED" > results-auto/signed.txt
if [ "$SIGNED" != "1" ]; then
  # Capture post-password prompt ONLY if no password field/text is present.
  python3 - <<'PY4'
import subprocess
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
try: x=open('/tmp/ui.xml').read()
except Exception: x=''
low=x.lower()
if 'password="true"' in x or 'enter your password' in low or 'كلمة المرور' in x:
    print('postpass-capture-skipped-password-screen')
else:
    open('results-auto/ui-postpass.xml','w').write(x)
    with open('results-auto/shot-postpass.png','wb') as f:
        subprocess.run(['adb','exec-out','screencap','-p'],stdout=f)
    print('postpass-captured')
PY4
  rm -f /tmp/ui.xml
fi
cd ..
git fetch -q origin derma-review || true
git reset -q --mixed origin/derma-review || true
git add -A derma-review/results-auto
git commit -qm 'auto counting results' || true
git push -q origin HEAD:derma-review || true
echo done
