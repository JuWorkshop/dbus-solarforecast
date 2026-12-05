
[![Forecast page](forecast_page.png)](forecast_page.png)


# dbus-solarforecast

PV production forecast for Victron Venus OS, with a gui-v2 page. No Node-RED needed.

- **forecast.solar**: hourly and daily forecast. The free plan covers today and tomorrow; an API key adds more days.
- **VRM**: hourly and daily `solar_yield_forecast`, plus hourly irradiance (`vrm_solar_irradiance_fc`).
- **Actual production**: PV power read from `com.victronenergy.system` and integrated per hour.

The **Forecast** page appears under **Settings → Integrations → UI Plugins → Forecast**, on the GX screen,
in the LAN Remote Console and on VRM. It shows hourly curves, daily bars and today/tomorrow totals.

Requires gui-v2 **v1.3.22 to v1.3.99**. This was tested on Venus OS v3.85 (gui-v2 1.3.22) and v3.86 (gui-v2 1.3.29).

## Install

On the GX, as root:

```bash
cd /data && wget -qO- https://github.com/JuWorkshop/dbus-solarforecast/releases/latest/download/dbus-solarforecast.tar.gz | tar xz && bash /data/dbus-solarforecast/install.sh
```

The first install creates `/data/dbus-solarforecast/config.ini`. Edit it, then restart the service:

```bash
vi /data/dbus-solarforecast/config.ini     # latitude, longitude, declinaison, azimut, kwc ; VRM token + site
svc -t /service/dbus-solarforecast
```

Leave `token` empty to use forecast.solar only. The service keeps running after a firmware update:
`install.sh` is re-run at boot from `/data/rc.local`.

## Update

Run the install line again. Your `config.ini` is kept.

## Uninstall

```bash
bash /data/dbus-solarforecast/uninstall.sh && rm -rf /data/dbus-solarforecast
```

## Troubleshooting

- **Log:** `tail -f /var/log/dbus-solarforecast/current | tai64nlocal`
- **Values:** `dbus -y com.victronenergy.solarforecast.pv / GetValue`
- **Page missing:** open `http://<gx-ip>/gui-v2/`, press F12, and check the `Victron gui version` line in the console.
  It must be in the supported range. If it is older than the gui-v2 package installed (`opkg list-installed | grep gui-v2`),
  another add-on may serve an old gui-v2 through `/data/apps/overlay-fs/data/venus/upper/gui-v2`.
- **forecast.solar `429`:** the free quota is counted per public IP. Other tools polling forecast.solar share it.

## D-Bus paths

Service `com.victronenergy.solarforecast.pv`, instance 0, MQTT `N/<portal>/solarforecast/0/...`.

| Path | Content |
|---|---|
| `/Fs/…`, `/Vrm/…` | `Status` (-1 waiting, 0 ok, 1 error, 2 rate limited, 3 disabled), `LastUpdate`, `LastError`, `Today`, `Tomorrow`, `TodayRemaining` (kWh), `Power` (W) |
| `/Fs/Hourly`, `/Vrm/Hourly`, `/Actual/Hourly` | JSON `{"d":[dates],"v":[[24 Wh per hour], …]}` |
| `/Fs/Daily`, `/Vrm/Daily` | JSON `{"d":[dates],"v":[kWh, …]}` |
| `/Vrm/Irradiance`, `/Vrm/IrradianceNow` | W/m² (hourly JSON, current hour) |
| `/Actual/Power`, `/Actual/Today` | measured PV power (W), today's production (kWh) |

## Rebuild the page

```bash
git -C gui-v2 show v1.3.22:tools/gui-v2-plugin-compiler.py > gui-v2-plugin-compiler.py
bash tools/build-plugin.sh gui-v2-plugin-compiler.py      # needs Qt 6 rcc, lupdate, lrelease in PATH
```
