#!/bin/bash
# Amr route 2026-12-19: normal system sign-in first (Play Store image),
# verify account saved in emulator, then app sign-in with saved account.
# Password only via RSA ciphertext, decrypted /tmp, typed, shredded.
set +x
export ANDROID_HOME=${ANDROID_HOME:-$ANDROID_SDK_ROOT}
export PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH
rm -rf derma-review/results-auto; mkdir -p derma-review/results-auto $HOME/.android/avd
export ANDROID_AVD_HOME=$HOME/.android/avd
cd derma-review
echo system-signin > results-auto/stage.txt
curl -sL -A 'Mozilla/5.0' -o app.xapk 'https://d.apkpure.net/b/XAPK/maaty.edu.derma_cosmetics?version=latest'
unzip -oq app.xapk
yes | sdkmanager --licenses >/dev/null 2>&1 || true
ls $ANDROID_HOME/system-images/android-34/google_apis_playstore >/dev/null 2>&1 || sdkmanager 'system-images;android-34;google_apis_playstore;x86_64' 'platform-tools' 'emulator' >/dev/null
echo no | avdmanager create avd -n review -k 'system-images;android-34;google_apis_playstore;x86_64' -d pixel_6 --force >/dev/null
sudo chmod 666 /dev/kvm || true
emulator -avd review -no-window -no-audio -gpu angle_indirect -no-snapshot -wipe-data -no-boot-anim >/tmp/emu.log 2>&1 &
for i in $(seq 1 72); do
  ST=$(adb devices 2>/dev/null | awk '$1 ~ /emulator/ {print $2}')
  echo "adb-state $i $ST"
  if [ "$ST" = "device" ]; then
    B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$B" = "1" ] && break
  elif [ "$ST" = "unauthorized" ] || [ "$ST" = "offline" ]; then
    adb reconnect offline >/dev/null 2>&1 || true
  fi
  sleep 5
done
B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
[ "$B" = "1" ] || { echo no-device; tail -20 /tmp/emu.log; exit 1; }
echo boot-done
adb shell settings put secure user_setup_complete 1 >/dev/null 2>&1 || true
adb shell settings put global device_provisioned 1 >/dev/null 2>&1 || true
adb shell settings put global stay_on_while_plugged_in 3 >/dev/null 2>&1 || true
adb shell svc power stayon true >/dev/null 2>&1 || true
adb shell settings put system screen_off_timeout 2147483647 >/dev/null 2>&1 || true
adb shell settings put secure lock_screen_lock_after_timeout 2147483647 >/dev/null 2>&1 || true
sleep 5
adb shell pm list packages com.android.vending > results-auto/playstore-pkg.txt 2>/dev/null || true
cat results-auto/playstore-pkg.txt
adb shell am start -a android.settings.ADD_ACCOUNT_SETTINGS --esa account_types com.google >/dev/null 2>&1 || adb shell am start -a android.settings.SYNC_SETTINGS >/dev/null 2>&1
sleep 8
python3 - <<'PYEOF'
import re, subprocess, time
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
def tap_text(x,pat,exact=False):
    if exact:
        m=re.search(r'text="'+re.escape(pat)+r'"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    else:
        m=re.search(r'text="[^"]*'+pat+r'[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x,re.I)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); return True
    return False
for i in range(36):
    x=dump(); texts=re.findall(r'text="([^"]+)"',x)
    print('sys-wait',i,texts[:12],flush=True)
    if 'Email or phone' in x or 'Use your Google Account' in x or EMAIL in x:
        break
    if 'Checking info' in x:
        time.sleep(5); continue
    tapped=False
    for pat in ['Google','Add account','Sign in','Get started','Start','Skip','Not now',"Don't copy",'Set up offline','Continue']:
        if tap_text(x,pat,exact=True):
            print('sys-tapped',pat,flush=True); tapped=True; break
    if not tapped and i in (8,16,24):
        subprocess.run(['adb','shell','am','start','-a','android.settings.ADD_ACCOUNT_SETTINGS','--esa','account_types','com.google'],capture_output=True)
    time.sleep(5)
# diagnostic dump of sign-in screen (no password yet)
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','results-auto/ui-sys-signin.xml'],capture_output=True)
filled=False
def try_type():
    x=dump()
    return EMAIL in x
for attempt in range(8):
    x=dump()
    if EMAIL in x and ('Use your Google Account' in x or 'Email or phone' in x or 'Welcome' in x):
        filled=True; break
    pkgs=set(re.findall(r'package="([^"]+)"',x))
    if pkgs & {'com.google.android.apps.nexuslauncher','com.google.android.googlequicksearchbox','com.android.launcher3'}:
        print('sys-left-signin-relaunch',attempt,flush=True)
        subprocess.run(['adb','shell','am','start','-a','android.settings.ADD_ACCOUNT_SETTINGS','--esa','account_types','com.google'],capture_output=True)
        time.sleep(10); continue
    # candidate field nodes: EditText, or wide clickable in middle band
    cands=[]
    for m in re.finditer(r'class="([^"]*)"[^>]*clickable="(true|false)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x):
        cls,click,a,b,c,d=m.group(1),m.group(2),*map(int,m.groups()[2:])
        if 'EditText' in cls or (click=='true' and c-a>600 and 60<d-b<220 and 600<b<1500):
            cands.append(((a+c)//2,(b+d)//2))
    if attempt < len(cands):
        tx,ty=cands[attempt]
    else:
        tx,ty=540,[850,950,1050,1150,750,1250][attempt % 6]
    print('sys-field-try',attempt,tx,ty,'cands',len(cands),flush=True)
    subprocess.run(['adb','shell','input','tap',str(tx),str(ty)]); time.sleep(3)
    x2=dump(); print('sys-field-focused','focused="true"' in x2,flush=True)
    if attempt==0:
        subprocess.run(['adb','shell','input','text',EMAIL])
    else:
        # keyevent-by-keyevent fallback
        for ch in EMAIL:
            if ch.isalpha(): code=str(29+ord(ch.lower())-97); subprocess.run(['adb','shell','input','keyevent',code])
            elif ch.isdigit(): subprocess.run(['adb','shell','input','keyevent',str(7+int(ch))])
            elif ch=='@': subprocess.run(['adb','shell','input','keyevent','77'])
            elif ch=='.': subprocess.run(['adb','shell','input','keyevent','56'])
            elif ch=='_': subprocess.run(['adb','shell','input','keycombination','59','69'])
            time.sleep(0.05)
    time.sleep(3)
    if try_type():
        filled=True; break
    # NO back key anywhere: it exits WebView sign-in to launcher/search.
print('sys-email-filled',filled,flush=True)
open('results-auto/sys-email-filled.txt','w').write('1' if filled else '0')
if filled:
    x=dump()
    if EMAIL in x:
        subprocess.run(['adb','shell','input','keyevent','66'])
    ok=False
    for i in range(12):
        time.sleep(5); x=dump()
        if EMAIL in x and ('password="true"' in x or 'Enter your password' in x or 'Welcome' in x):
            ok=True; break
        print('sys-wait-pass-screen',i,flush=True)
    print('sys-password-screen',ok,flush=True)
    open('results-auto/sys-pass-screen.txt','w').write('1' if ok else '0')
PYEOF
rm -f /tmp/ui.xml
if [ "$(cat results-auto/sys-email-filled.txt 2>/dev/null)" != "1" ]; then
  echo email-not-filled > results-auto/stage.txt; echo 0 > results-auto/sys-saved.txt; echo 0 > results-auto/signed.txt
  cd ..; git config user.name review-bot; git config user.email review-bot@users.noreply.github.com
  git fetch -q origin derma-review || true; git reset -q --mixed origin/derma-review || true
  git add -A derma-review/results-auto; git commit -qm 'system signin email field diagnostic' || true; git push -q origin HEAD:derma-review || true
  echo aborted-email-not-filled; exit 0
fi
openssl genrsa -out /tmp/ci-key.pem 2048 >/dev/null 2>&1
openssl rsa -in /tmp/ci-key.pem -pubout -out results-auto/ci-pub.pem >/dev/null 2>&1
rm -f results-auto/pass.enc.b64
cd ..
git config user.name review-bot; git config user.email review-bot@users.noreply.github.com
git add derma-review/results-auto/ci-pub.pem derma-review/results-auto/stage.txt derma-review/results-auto/playstore-pkg.txt derma-review/results-auto/sys-email-filled.txt derma-review/results-auto/sys-pass-screen.txt derma-review/results-auto/ui-sys-signin.xml
git commit -qm 'system signin session pubkey' || true
git push -q origin HEAD:derma-review || true
cd derma-review
echo pubkey-published
cat > /tmp/refill.py <<'PYEOFR'
import re, subprocess, time
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
def tap_text(x,pat):
    m=re.search(r'text="'+re.escape(pat)+r'"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    if m:
        a,b,c,d=map(int,m.groups()); subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); return True
    return False
subprocess.run(['adb','shell','am','start','-a','android.settings.ADD_ACCOUNT_SETTINGS','--esa','account_types','com.google'],capture_output=True)
for i in range(72):
    x=dump()
    if 'Use your Google Account' in x: break
    if 'Checking info' in x: time.sleep(5); continue
    for pat in ['Google','Add account','Sign in','Continue']:
        if tap_text(x,pat): break
    time.sleep(5)
x=dump()
m=re.search(r'class="android.widget.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups()); subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(3)
subprocess.run(['adb','shell','input','text',EMAIL]); time.sleep(3)
x=dump()
if EMAIL in x:
    subprocess.run(['adb','shell','input','keyevent','66'])
for i in range(12):
    time.sleep(5); x=dump()
    if EMAIL in x and ('password="true"' in x or 'Enter your password' in x or 'Welcome' in x):
        print('refill-password-screen-ok',flush=True); break
else:
    print('refill-password-screen-fail',flush=True)
PYEOFR
for i in $(seq 1 60); do
  git -C .. fetch -q origin derma-review 2>/dev/null || true
  if git -C .. cat-file -e origin/derma-review:derma-review/results-auto/pass.enc.b64 2>/dev/null; then
    git -C .. show origin/derma-review:derma-review/results-auto/pass.enc.b64 > /tmp/pass.enc.b64
    break
  fi
  adb shell input keyevent 224 >/dev/null 2>&1 || true
  FOCUS=$(adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity || true)
  echo "keepalive $i $FOCUS"
  case "$FOCUS" in *nexuslauncher*|*googlequicksearchbox*|*launcher3*)
    echo keepalive-relaunch-signin
    python3 /tmp/refill.py || true
    ;;
  esac
  sleep 20
done
publish() {
  # Scrub: delete any result file containing the password string, then shred it.
  if [ -s /tmp/pass.txt ]; then
    grep -rlF -f /tmp/pass.txt results-auto 2>/dev/null | while read -r f; do echo "scrubbed-result-file"; rm -f "$f"; done
    shred -u /tmp/pass.txt 2>/dev/null || rm -f /tmp/pass.txt
  fi
  rm -f results-auto/pass.enc.b64
  cd ..
  git fetch -q origin derma-review || true
  git reset -q --mixed origin/derma-review || true
  git add -A derma-review/results-auto
  git commit -qm 'system signin counting results' || true
  git push -q origin HEAD:derma-review || true
  echo done
}
capture_safe() {
  python3 - "$1" <<'PYEOF4'
import subprocess, sys
name=sys.argv[1]
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
try: x=open('/tmp/ui.xml').read()
except Exception: x=''
low=x.lower()
try: pw=open('/tmp/pass.txt').read().strip()
except Exception: pw=''
pkgs=set(__import__('re').findall(r'package="([^"]+)"',x))
bad={'com.google.android.apps.nexuslauncher','com.google.android.googlequicksearchbox','com.android.launcher3'}
if 'password="true"' in x or 'enter your password' in low or (pw and pw in x) or (pkgs & bad):
    print(name+'-capture-skipped-password-screen')
else:
    open('results-auto/ui-'+name+'.xml','w').write(x)
    with open('results-auto/shot-'+name+'.png','wb') as f:
        subprocess.run(['adb','exec-out','screencap','-p'],stdout=f)
    print(name+'-captured')
PYEOF4
  rm -f /tmp/ui.xml
}
if [ ! -s /tmp/pass.enc.b64 ]; then echo no-ciphertext; echo 0 > results-auto/signed.txt; echo no-ciphertext > results-auto/stage.txt; publish; exit 0; fi
FOCUS=$(adb shell dumpsys activity activities 2>/dev/null | grep -m1 topResumedActivity || true)
echo "pre-decrypt-focus $FOCUS"
case "$FOCUS" in *com.google.android.gms*) echo signin-still-open ;;
  *) echo signin-reopen-before-decrypt; python3 /tmp/refill.py || true ;;
esac
base64 -d /tmp/pass.enc.b64 > /tmp/pass.enc
openssl pkeyutl -decrypt -inkey /tmp/ci-key.pem -pkeyopt rsa_padding_mode:oaep -in /tmp/pass.enc -out /tmp/pass.txt
python3 - <<'PYEOF2'
import re, subprocess, time
pw=open('/tmp/pass.txt').read().strip()
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
# STRICT GUARD: type only on confirmed Google password screen.
guard=False
for gi in range(6):
    x=dump()
    pkgs=set(re.findall(r'package="([^"]+)"',x))
    bad={'com.google.android.apps.nexuslauncher','com.google.android.googlequicksearchbox','com.android.launcher3'}
    has_pw_field='password="true"' in x
    has_marker=('Enter your password' in x or 'Welcome' in x)
    google_pkg=bool(pkgs & {'com.google.android.gms','com.android.chrome','com.google.android.webview'})
    guard = bool(EMAIL in x and has_pw_field and has_marker and google_pkg and not (pkgs & bad))
    print('sys-password-guard',gi,guard,'pkgs',sorted(pkgs)[:6],flush=True)
    if guard: break
    time.sleep(5)
open('results-auto/sys-guard.txt','w').write('1' if guard else '0')
if not guard:
    print('sys-guard-abort-no-typing',flush=True)
    raise SystemExit(3)
m=re.search(r'password="true"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(2)
subprocess.run(['adb','shell','input','keycombination','113','29']); time.sleep(1)
subprocess.run(['adb','shell','input','keyevent','67']); time.sleep(1)
subprocess.run(['adb','shell','input','text',pw]); time.sleep(2)
x=dump()
if not ('password="true"' in x and EMAIL in x):
    print('sys-left-password-screen-after-typing-abort',flush=True)
    open('results-auto/sys-guard.txt','w').write('0')
    raise SystemExit(4)
m=re.search(r'text="Next"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups()); subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
else:
    subprocess.run(['adb','shell','input','keyevent','66'])
print('sys-password-submitted',flush=True)
PYEOF2
GUARD_RC=$?
shred -u /tmp/pass.enc /tmp/pass.enc.b64 /tmp/ci-key.pem 2>/dev/null || rm -f /tmp/pass.enc /tmp/pass.enc.b64 /tmp/ci-key.pem
rm -f /tmp/ui.xml
if [ "$GUARD_RC" != "0" ] || [ "$(cat results-auto/sys-guard.txt 2>/dev/null)" != "1" ]; then
  echo guard-abort > results-auto/stage.txt; echo 0 > results-auto/sys-saved.txt; echo 0 > results-auto/signed.txt
  capture_safe sys-guard-abort
  publish
  exit 0
fi
SYS=$(python3 - <<'PYEOF3'
import re, subprocess, time, sys
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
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
def account_saved():
    r=subprocess.run(['adb','shell','dumpsys','account'],capture_output=True,text=True)
    return EMAIL in (r.stdout or '')
saved=0
for i in range(30):
    if account_saved():
        saved=1; print('account-saved-dumpsys',file=sys.stderr,flush=True); break
    x=dump(); texts=re.findall(r'text="([^"]+)"',x)
    try: pw=open('/tmp/pass.txt').read().strip()
    except Exception: pw=''
    safe=[t.replace(pw,'[redacted]') if pw else t for t in texts]
    print('sys-postpass',i,safe[:16],file=sys.stderr,flush=True)
    joined=' '.join(texts).lower()
    if any(k in joined for k in ["couldn't sign you in","could not sign","couldn't verify","try another way","get a verification code","enter the code","check your email","recovery email","verify your identity","2-step","two-step","security code","confirm your recovery","wrong password","incorrect password"]):
        print('sys-verify-or-block',file=sys.stderr,flush=True); break
    tapped=False
    for pat in ['I agree','Accept','Continue','More','Next','Skip','Not now','OK','Allow','Turn on','Done']:
        if pat in texts and tap_text(x,pat):
            print('sys-tapped',pat,file=sys.stderr,flush=True); tapped=True; break
    time.sleep(8 if tapped else 10)
if not saved and account_saved():
    saved=1
print(saved)
PYEOF3
)
SYS=$(echo "$SYS" | tail -1)
rm -f /tmp/ui.xml
echo "sys-saved=$SYS"
echo "$SYS" > results-auto/sys-saved.txt
if [ "$SYS" != "1" ]; then
  echo system-blocked > results-auto/stage.txt
  echo 0 > results-auto/signed.txt
  capture_safe sys-postpass
  publish
  exit 0
fi
adb shell am start -a android.settings.SYNC_SETTINGS >/dev/null 2>&1
sleep 6
capture_safe accounts-saved
echo app-signin > results-auto/stage.txt
adb install-multiple -r -g maaty.edu.derma_cosmetics.apk config.en.apk config.mdpi.apk config.fr.apk config.arm64_v8a.apk >/dev/null
adb shell monkey -p maaty.edu.derma_cosmetics -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 18
SIGNED=$(python3 - <<'PYEOF5'
import re, subprocess, time, sys
EMAIL='amr.elsayed.dermacosmetics@gmail.com'
def dump():
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml','/tmp/ui.xml'],capture_output=True)
    try: return open('/tmp/ui.xml').read()
    except Exception: return ''
def tap_text(x,pat,exact=False):
    if exact:
        m=re.search(r'text="'+re.escape(pat)+r'"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
    else:
        m=re.search(r'text="[^"]*'+re.escape(pat)+r'[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x,re.I)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); return True
    return False
signed=0
for i in range(48):
    x=dump(); texts=re.findall(r'text="([^"]+)"',x)
    print('app',i,len(texts),file=sys.stderr,flush=True)
    if 'Company' in texts and 'Skin' in texts:
        signed=1; break
    joined=' '.join(texts).lower()
    if any(k in joined for k in ["couldn't sign you in","could not sign","couldn't verify","try another way","get a verification code","enter the code","check your email","verify your identity","2-step","two-step","security code","wrong password"]):
        print('app-verify-or-block',file=sys.stderr,flush=True); break
    tapped=False
    if EMAIL in x and tap_text(x,EMAIL):
        print('app-tapped-saved-account',file=sys.stderr,flush=True); tapped=True
    else:
        for pat in ['Sign in','Continue as','Continue','I agree','Accept','Allow','OK','Next','Skip','Not now']:
            if tap_text(x,pat,exact=True):
                print('app-tapped',pat,file=sys.stderr,flush=True); tapped=True; break
    if not tapped and i in (6,14,22):
        subprocess.run(['adb','shell','input','tap','540','2029'])
    time.sleep(8 if tapped else 10)
print(signed)
PYEOF5
)
SIGNED=$(echo "$SIGNED" | tail -1)
rm -f /tmp/ui.xml
echo "signed=$SIGNED"
echo "$SIGNED" > results-auto/signed.txt
if [ "$SIGNED" = "1" ]; then
  echo counting > results-auto/stage.txt
  sleep 3
  adb exec-out screencap -p > results-auto/shot-home.png
  python3 - <<'PYEOF6'
import re, subprocess, time
subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
subprocess.run(['adb','pull','/sdcard/ui.xml','results-auto/ui-home.xml'],capture_output=True)
x=open('results-auto/ui-home.xml').read()
m=re.search(r'text="Company"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
time.sleep(8)
PYEOF6
  for i in $(seq -w 0 59); do
    adb exec-out screencap -p > results-auto/shot-company-$i.png
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml results-auto/ui-company-$i.xml >/dev/null 2>&1
    adb shell input swipe 540 1850 540 450 500
    sleep 1
  done
  echo counting-captured
else
  echo app-blocked > results-auto/stage.txt
  capture_safe app-postpass
fi
publish
