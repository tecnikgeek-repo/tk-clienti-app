#!/bin/bash
# Prova vera sull'emulatore: tk-note installata e aperta una volta, poi tk-clienti le manda conto e PDF con tk-note
# già aperta (come a schermo diviso sul tablet). Alla fine si guarda cosa è arrivato in tk-note.
set -x
adb install -r tk-note-app/build/app/outputs/flutter-apk/app-debug.apk
mkdir -p esito
adb shell am start -n it.pietrodefilippis.tknote/.MainActivity
sleep 25
adb exec-out screencap -p > esito/1-avvio.png || true
S=$(adb shell wm size | grep -o '[0-9]*x[0-9]*' | tail -1); W=${S%x*}; H=${S#*x}
adb shell input tap $((W/2)) $((H*93/100))
sleep 8
adb exec-out screencap -p > esito/2-dopo-inizia.png || true
adb shell input keyevent KEYCODE_HOME
sleep 3
adb shell am force-stop it.pietrodefilippis.tknote
sleep 2
adb logcat -c
# a schermo diviso tk-clienti resta visibile: qui la si riporta davanti a ogni «PROVA davanti», e le si dà il permesso
# di aprire tk-note anche da dietro (appena è installata)
(
  n=0
  for i in $(seq 1 600); do
    sleep 2
    adb shell appops set it.pietrodefilippis.tkclienti SYSTEM_ALERT_WINDOW allow >/dev/null 2>&1
    c=$(grep -c "PROVA davanti" esito/prova.txt 2>/dev/null || echo 0)
    if [ "$c" -gt "$n" ]; then
      n=$c
      adb shell am start -n it.pietrodefilippis.tkclienti/.MainActivity >/dev/null 2>&1
      echo "davanti $n" >> esito/davanti.txt
    fi
  done
) &
timeout 900 flutter test integration_test/coppia_test.dart -d emulator-5554 2>&1 | tee esito/prova.txt || true
sleep 15
adb exec-out screencap -p > esito/3-arrivo.png || true
adb logcat -d > esito/logcat.txt || true
adb shell run-as it.pietrodefilippis.tknote find . -maxdepth 4 -not -path './app_flutter*' -not -path './code_cache*' > esito/file-tknote.txt 2>&1 || true
adb exec-out run-as it.pietrodefilippis.tknote cat databases/tk_note.db > esito/tk_note.db || true
sqlite3 esito/tk_note.db "select 'CARTELLA', id, nome from cartelle; select 'NOTA', id, cartella, lista, titolo from note; select 'DOC', id, cartella, nome, file from documenti;" > esito/db.txt 2>&1 || true
cat esito/db.txt || true
grep -E "PROVA|TkCoppia|Background activity|Abort background|tknote.DA_TKCLIENTI" esito/logcat.txt | cut -c1-240 | tail -60 || true
kill %1 2>/dev/null || true
