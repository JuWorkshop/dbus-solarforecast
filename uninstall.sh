#!/bin/bash
# dbus-solarforecast : retrait complet (le dossier /data/dbus-solarforecast est conservé).
set -u
PKG=/data/dbus-solarforecast
RCL=/data/rc.local
if [ -L /service/dbus-solarforecast ]; then
    svc -d /service/dbus-solarforecast /service/dbus-solarforecast/log 2>/dev/null
    rm -f /service/dbus-solarforecast
    svc -x "$PKG/service" "$PKG/service/log" 2>/dev/null
    echo "[uninstall] service arrêté"
fi
[ -f "$RCL" ] && sed -i "\#$PKG/install.sh#d" "$RCL"
bash "$PKG/plugin.sh" remove
echo "[uninstall] terminé ; supprimer le dossier : rm -rf $PKG"
