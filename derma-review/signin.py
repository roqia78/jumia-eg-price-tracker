import re, subprocess, time

def dump(name):
    subprocess.run(['adb','shell','uiautomator','dump','/sdcard/ui.xml'],capture_output=True)
    subprocess.run(['adb','pull','/sdcard/ui.xml',name],capture_output=True)
    subprocess.run('adb exec-out screencap -p > '+name.replace('ui-','shot-').replace('.xml','.png'),shell=True)
    try:
        return open(name).read()
    except Exception:
        return ''

def texts(x):
    return re.findall(r'text="([^"]+)"',x)[:40]

def tap_text(x,pat):
    m=re.search(r'text="[^"]*'+pat+r'[^"]*"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x,re.I)
    if m:
        a,b,c,d=map(int,m.groups())
        subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)])
        return True
    return False

# Tap Google Sign in button (bounds from ui-home.xml)
subprocess.run(['adb','shell','input','tap','540','2029'])
time.sleep(15)
x=dump('results/ui-signin1.xml'); print('signin1:',texts(x),flush=True)
for pat in ['Add account','Use another account','add another']:
    if tap_text(x,pat):
        print('tapped',pat,flush=True); time.sleep(10); break
x=dump('results/ui-signin2.xml'); print('signin2:',texts(x),flush=True)
m=re.search(r'class="android.widget.EditText"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"',x)
if m:
    a,b,c,d=map(int,m.groups())
    subprocess.run(['adb','shell','input','tap',str((a+c)//2),str((b+d)//2)]); time.sleep(2)
    subprocess.run("adb shell \"input text 'ehdaa78323@gmail.com'\"",shell=True); time.sleep(2)
    subprocess.run(['adb','shell','input','keyevent','4']); time.sleep(2)
    x=dump('results/ui-signin3.xml'); print('signin3:',texts(x),flush=True)
    for pat in ['Next','Continue']:
        pass
    for pat in ['Next','Continue']:
        if tap_text(x,pat):
            print('tapped next',flush=True); break
    else:
        subprocess.run(['adb','shell','input','keyevent','66'])
    time.sleep(15)
x=dump('results/ui-signin4.xml'); print('signin4:',texts(x),flush=True)
signed=False
for i in range(48):
    if 'Company' in x or 'Cosmo-Brand' in x or ('Skin' in x and 'Hair' in x):
        print('SIGNED_IN',flush=True); signed=True; break
    if 'password="true"' in x or 'Enter your password' in x or 'Forgot password' in x:
        print('PASSWORD_FIELD_STOP',flush=True); break
    time.sleep(10)
    x=dump('results/ui-wait.xml')
    if i%6==0:
        print('waiting',i,texts(x)[:20],flush=True)
else:
    print('WAIT_TIMEOUT',flush=True)
x=dump('results/ui-after.xml'); print('after:',texts(x),flush=True)
if signed and tap_text(x,'Company'):
    print('tapped Company',flush=True)
