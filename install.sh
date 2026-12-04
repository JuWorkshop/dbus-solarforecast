#!/bin/bash
# dbus-solarforecast : installation, et ré-application à chaque démarrage (ligne dans /data/rc.local).
set -u
PKG=/data/dbus-solarforecast
RCL=/data/rc.local
LINE="bash $PKG/install.sh > /dev/null 2>&1 &"

chmod 755 "$PKG/dbus_solarforecast.py" "$PKG/service/run" "$PKG/service/log/run" \
          "$PKG/install.sh" "$PKG/uninstall.sh" "$PKG/plugin.sh" "$PKG/tools/build-plugin.sh" 2>/dev/null

# config.ini : créé depuis config.sample.ini à la première installation, jamais écrasé ensuite
if [ ! -f "$PKG/config.ini" ]; then
    cp "$PKG/config.sample.ini" "$PKG/config.ini"
    echo "[install] config.ini créé : renseigner latitude/longitude/kwc (et token/site VRM), puis svc -t /service/dbus-solarforecast"
fi
grep -q '^token *= *$' "$PKG/config.ini" && echo "[install] note : token VRM vide dans config.ini (VRM inactif)"

# démarrage automatique
[ -f "$RCL" ] || { echo '#!/bin/bash' > "$RCL"; chmod 755 "$RCL"; }
grep -qF "$PKG/install.sh" "$RCL" || echo "$LINE" >> "$RCL"

# service runit
if [ ! -L /service/dbus-solarforecast ]; then
    ln -s "$PKG/service" /service/dbus-solarforecast
    echo "[install] service dbus-solarforecast lié (démarrage par svscan sous ~5 s)"
else
    svc -t /service/dbus-solarforecast 2>/dev/null && echo "[install] service dbus-solarforecast redémarré"
fi

# plugin gui-v2
bash "$PKG/plugin.sh" apply
r=$?
[ $r = 1 ] && echo "[install] plugin : erreur"
echo "[install] log : tail -f /var/log/dbus-solarforecast/current | tai64nlocal"
exit 0
