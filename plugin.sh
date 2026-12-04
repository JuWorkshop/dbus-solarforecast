#!/bin/bash
# dbus-solarforecast : plugin gui-v2 "Forecast" (Settings > Integrations > UI Plugins > Forecast).
# Écran local + Remote Console LAN/VRM sans recompiler : le WASM charge les plugins par MQTT.
#
#   bash plugin.sh apply [force]   installe plugin/Forecast.json si la gui-v2 installée (opkg) est dans
#                                  GUI_MIN..GUI_MAX ; "force" : sans vérifier la version
#   bash plugin.sh remove
#   bash plugin.sh status
#
#   Code retour de apply : 0 inchangé / non applicable, 10 installé ou mis à jour, 1 erreur
set -u

PKG=/data/dbus-solarforecast
SRC=$PKG/plugin/Forecast.json
APP=/data/apps/available/Forecast
LINK=/data/apps/enabled/Forecast
GUI_MIN=1.3.22                    # plage de gui-v2 pour laquelle le plugin est compilé
GUI_MAX=1.3.99

log() { echo "[plugin] $*"; }
gui_version() {                   # version du paquet gui-v2 installé (WASM, sinon GUI locale)
    opkg list-installed 2>/dev/null | awk '$1=="gui-v2-webassembly"||$1=="gui-v2"{print $3; exit}' | sed 's/-.*//'
}
ver_num() { echo "$1" | awk -F. '{printf "%d%03d%03d", $1, $2, $3}'; }

version_ok() {
    local v
    v=$(gui_version)
    if [ -z "$v" ]; then
        log "version de gui-v2 inconnue (opkg) : plugin non installé. Forcer : bash $0 apply force"
        return 1
    fi
    if [ "$(ver_num "$v")" -lt "$(ver_num $GUI_MIN)" ] || [ "$(ver_num "$v")" -gt "$(ver_num $GUI_MAX)" ]; then
        log "gui-v2 $v hors de la plage du plugin ($GUI_MIN..$GUI_MAX) : plugin non installé."
        return 1
    fi
    return 0
}

restart_gui() {
    [ -d /service/start-gui ] && svc -t /service/start-gui && log "GUI local redémarré"
    return 0
}

do_apply() {
    [ "${1:-}" = "force" ] || version_ok || return 0
    [ -f "$SRC" ] || { log "absent : $SRC"; return 1; }
    mkdir -p "$APP/gui-v2" /data/apps/enabled
    [ -L "$LINK" ] || ln -s "$APP" "$LINK"
    if cmp -s "$SRC" "$APP/gui-v2/Forecast.json"; then
        log "plugin déjà à jour."
        return 0
    fi
    cp "$SRC" "$APP/gui-v2/Forecast.json.new" && mv "$APP/gui-v2/Forecast.json.new" "$APP/gui-v2/Forecast.json" \
        || { log "copie échouée"; return 1; }
    log "plugin installé : $APP/gui-v2/Forecast.json"
    restart_gui
    log "navigateur : recharger http://<gx>/gui-v2/ (Ctrl+Maj+R) ; Settings > Integrations > UI Plugins > Forecast"
    return 10
}

do_remove() {
    local had=0
    [ -e "$LINK" ] || [ -d "$APP" ] && had=1
    rm -f "$LINK"
    rm -rf "$APP"
    log "plugin retiré"
    [ $had = 1 ] && restart_gui
    return 0
}

do_status() {
    if [ -L "$LINK" ] && [ -f "$APP/gui-v2/Forecast.json" ]; then
        log "installé : $(grep -o '"version": "[^"]*"\|"minRequiredVersion": "[^"]*"\|"maxRequiredVersion": "[^"]*"' \
            "$APP/gui-v2/Forecast.json" | tr '\n' ' ')"
        cmp -s "$SRC" "$APP/gui-v2/Forecast.json" && log "identique à $SRC" || log "différent de $SRC"
    else
        log "non installé"
    fi
}

case "${1:-}" in
    apply)  do_apply "${2:-}" ;;
    remove) do_remove ;;
    status) do_status ;;
    *) echo "usage : $0 apply [force] | remove | status"; exit 2 ;;
esac
