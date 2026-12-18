#!/bin/bash
set -x
export ANDROID_HOME=${ANDROID_HOME:-$ANDROID_SDK_ROOT}
export PATH=$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH
mkdir -p derma-review/results $HOME/.android/avd
export ANDROID_AVD_HOME=$HOME/.android/avd
cd derma-review
curl -sL -A 'Mozilla/5.0' -o app.xapk 'https://d.apkpure.net/b/XAPK/maaty.edu.derma_cosmetics?version=latest'
ls -lh app.xapk
unzip -o app.xapk
yes | sdkmanager --licenses >/dev/null 2>&1 || true
ls $ANDROID_HOME/system-images/android-34/ 2>/dev/null || sdkmanager 'system-images;android-34;google_apis;x86_64' 'platform-tools' 'emulator'
echo no | avdmanager create avd -n review -k 'system-images;android-34;google_apis;x86_64' -d pixel_6 --force
sudo chmod 666 /dev/kvm || true
emulator -avd review -no-window -no-audio -gpu swiftshader_indirect -no-snapshot -wipe-data &
timeout 120 adb wait-for-device || { echo no-device; ls $ANDROID_AVD_HOME; exit 1; }
for i in $(seq 1 60); do
  B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  echo "boot=$B"; [ "$B" = "1" ] && break; sleep 5
done
adb install-multiple -r -g maaty.edu.derma_cosmetics.apk config.en.apk config.mdpi.apk config.fr.apk config.arm64_v8a.apk
adb shell monkey -p maaty.edu.derma_cosmetics -c android.intent.category.LAUNCHER 1
sleep 30
adb shell uiautomator dump /sdcard/ui.xml; adb pull /sdcard/ui.xml results/ui-home.xml
adb exec-out screencap -p > results/shot-home.png
python3 signin.py
cd ..; git config user.name review-bot; git config user.email review-bot@users.noreply.github.com; git add derma-review/results; git commit -m 'signin probe results' || true; git push origin HEAD:derma-review || true; cd derma-review
sleep 5
for i in $(seq -w 0 34); do
  adb exec-out screencap -p > results/shot-company-$i.png
  adb shell input swipe 540 1850 540 450 500
  sleep 1
done
adb shell uiautomator dump /sdcard/ui.xml; adb pull /sdcard/ui.xml results/ui-end.xml
adb exec-out screencap -p > results/shot-end.png
cd ..
git config user.name review-bot; git config user.email review-bot@users.noreply.github.com
git add derma-review/results
git commit -m "derma review results" || echo nothing
git push origin HEAD:derma-review || true
ls -lh derma-review/results | head -50
