#!/usr/bin/env python3
"""dbus-solarforecast : prévision de production PV dans Venus OS (remplace le flow Node-RED).

Sources :
  - forecast.solar  /estimate (1 requête donne puissance, cumul et totaux journaliers) ;
  - API VRM         stats solar_yield_forecast (heures + jours) et vrm_solar_irradiance_fc ;
  - production réelle : puissance PV de com.victronenergy.system, intégrée par heure (aujourd'hui).
Publie com.victronenergy.solarforecast.pv (MQTT : N/<portal>/solarforecast/0/...), lu par la
page gui-v2 « Forecast ». Lecture seule.
"""

import configparser
import datetime as dt
import json
import logging
import os
import signal
import sys
import threading
import time
import urllib.error
import urllib.request

from gi.repository import GLib
import dbus
import dbus.mainloop.glib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
for p in ('/opt/victronenergy/dbus-systemcalc-py/ext/velib_python',
          os.path.join(HERE, 'ext', 'velib_python')):
    if os.path.isdir(p) and p not in sys.path:
        sys.path.insert(1, p)
from vedbus import VeDbusService  # noqa: E402

import forecast_lib as fl  # noqa: E402

VERSION = '1.1'
log = logging.getLogger('dbus-solarforecast')

SYSTEM = 'com.victronenergy.system'
PV_PATHS = ['/Dc/Pv/Power'] + ['/Ac/{}/L{}/Power'.format(g, n)
                               for g in ('PvOnGrid', 'PvOnOutput', 'PvOnGenset') for n in (1, 2, 3)]


def load_config(path):
    cp = configparser.ConfigParser(interpolation=None)
    cp.optionxform = str
    cp.read(path, encoding='utf-8')
    g = cp.get
    return {
        'latitude': g('site', 'latitude', fallback='').strip(),
        'longitude': g('site', 'longitude', fallback='').strip(),
        'declination': g('site', 'declinaison', fallback='37').strip(),
        'azimuth': g('site', 'azimut', fallback='0').strip(),
        'kwp': g('site', 'kwc', fallback='1').strip(),
        'fs_enabled': cp.getboolean('forecast.solar', 'actif', fallback=True),
        'fs_url': g('forecast.solar', 'url', fallback='https://api.forecast.solar').strip(),
        'fs_apikey': g('forecast.solar', 'apikey', fallback='').strip(),
        'fs_period': cp.getfloat('forecast.solar', 'periode', fallback=1800.0),
        'vrm_enabled': cp.getboolean('vrm', 'actif', fallback=True),
        'vrm_url': g('vrm', 'url', fallback='https://vrmapi.victronenergy.com/v2').strip().rstrip('/'),
        'vrm_token': g('vrm', 'token', fallback='').strip(),
        'vrm_site': g('vrm', 'site', fallback='').strip(),
        'vrm_period': cp.getfloat('vrm', 'periode', fallback=3600.0),
        'vrm_hour_days': cp.getint('vrm', 'jours_horaires', fallback=2),
        'vrm_days': cp.getint('vrm', 'jours', fallback=7),
        'timeout': cp.getfloat('reseau', 'timeout', fallback=20.0),
        'retry': cp.getfloat('reseau', 'reessai', fallback=600.0),
        'act_enabled': cp.getboolean('reel', 'actif', fallback=True),
        'act_period': cp.getfloat('reel', 'periode', fallback=5.0),
        'act_save': cp.getfloat('reel', 'sauvegarde', fallback=600.0),
        'act_file': g('reel', 'fichier', fallback=os.path.join(HERE, 'reel.json')).strip(),
        'service': g('dbus', 'service', fallback='com.victronenergy.solarforecast.pv').strip(),
        'instance': cp.getint('dbus', 'instance', fallback=0),
    }


def http_json(url, timeout, headers=None):
    h = {'Accept': 'application/json', 'User-Agent': 'dbus-solarforecast/' + VERSION}
    h.update(headers or {})
    with urllib.request.urlopen(urllib.request.Request(url, headers=h), timeout=timeout) as r:
        return json.loads(r.read().decode('utf-8', errors='replace')), r.headers


def http_err(e):
    """Message court : 'HTTP 401 Authentication failed' plutôt que le corps JSON entier."""
    if isinstance(e, urllib.error.HTTPError):
        try:
            body = e.read().decode('utf-8', errors='replace')
        except Exception:
            body = ''
        text = body[:160]
        try:
            j = json.loads(body)
            m = j.get('errors') or (j.get('message') or {}).get('text') if isinstance(j, dict) else None
            if m:
                text = m if isinstance(m, str) else json.dumps(m)[:160]
        except ValueError:
            pass
        return 'HTTP {} {}'.format(e.code, text).strip()
    return str(e)[:200]


# ========================================================================== service
class ForecastService:
    def __init__(self, cfg, bus):
        self.cfg = cfg
        self.bus = bus
        self.lock = threading.Lock()
        self.fs = None                      # FsData
        self.vrm = {}                       # {'hours': [...], 'days': [...], 'irr': [...]}
        self.act = fl.Actual(gap_max=max(30.0, 6 * cfg['act_period']))
        if cfg['act_enabled'] and os.path.exists(cfg['act_file']):
            with open(cfg['act_file'], encoding='utf-8') as f:
                if self.act.load(f.read(), time.time()):
                    log.info("production réelle du jour reprise : %.2f kWh", self.act.today_kwh())
        self.sys_ok = None

        s = VeDbusService(cfg['service'], bus=bus, register=False)
        s.add_path('/Mgmt/ProcessName', __file__)
        s.add_path('/Mgmt/ProcessVersion', VERSION)
        s.add_path('/Mgmt/Connection', 'forecast.solar + VRM')
        s.add_path('/DeviceInstance', cfg['instance'])
        s.add_path('/ProductId', 0xFFFF)
        s.add_path('/ProductName', 'Solar forecast')
        s.add_path('/CustomName', 'Forecast')
        s.add_path('/FirmwareVersion', VERSION)
        s.add_path('/Connected', 0)
        s.add_path('/Config/Text', '{}, {} · {} kWc · incl. {}° · az. {}°'.format(
            cfg['latitude'], cfg['longitude'], cfg['kwp'], cfg['declination'], cfg['azimuth']))
        # Status : -1 en attente, 0 ok, 1 erreur, 2 limite de requêtes atteinte, 3 désactivé
        for src in ('Fs', 'Vrm'):
            s.add_path('/%s/Status' % src, -1)
            s.add_path('/%s/LastUpdate' % src, None)
            s.add_path('/%s/LastError' % src, '')
            for p in ('Power', 'Today', 'Tomorrow', 'TodayRemaining'):
                s.add_path('/%s/%s' % (src, p), None)
            s.add_path('/%s/Hourly' % src, '')
            s.add_path('/%s/Daily' % src, '')
        s.add_path('/Fs/RateLimit/Remaining', None)
        s.add_path('/Fs/RateLimit/Limit', None)
        s.add_path('/Fs/Place', '')
        s.add_path('/Vrm/Irradiance', '')
        s.add_path('/Vrm/IrradianceNow', None)
        s.add_path('/Actual/Valid', 0)
        s.add_path('/Actual/Power', None)
        s.add_path('/Actual/Today', None)
        s.add_path('/Actual/Hourly', '')
        s.register()
        self.s = s
        if not cfg['fs_enabled']:
            s['/Fs/Status'] = 3
        if not cfg['vrm_enabled']:
            s['/Vrm/Status'] = 3
        log.info("service %s (instance %d)", cfg['service'], cfg['instance'])

    # ------------------------------------------------------------- résultats des threads HTTP
    def set_fs(self, data):
        with self.lock:
            self.fs = data
        s = self.s
        s['/Fs/Status'] = 0
        s['/Fs/LastUpdate'] = int(time.time())
        s['/Fs/LastError'] = ''
        s['/Fs/Place'] = data.place
        s['/Fs/RateLimit/Remaining'] = data.rl_remaining
        s['/Fs/RateLimit/Limit'] = data.rl_limit
        self.recompute()
        return False

    def set_vrm(self, data):
        with self.lock:
            self.vrm = data
        self.s['/Vrm/Status'] = 0
        self.s['/Vrm/LastUpdate'] = int(time.time())
        self.s['/Vrm/LastError'] = ''
        self.recompute()
        return False

    def set_error(self, src, status, text, rl=None):
        self.s['/%s/Status' % src] = status
        self.s['/%s/LastError' % src] = text[:200]
        if rl is not None:
            self.s['/Fs/RateLimit/Remaining'] = rl[0]
            if rl[1] is not None:
                self.s['/Fs/RateLimit/Limit'] = rl[1]
        self.s['/Connected'] = int(self.s['/Fs/Status'] == 0 or self.s['/Vrm/Status'] == 0)
        return False

    # ------------------------------------------------------------- valeurs dérivées (thread GLib)
    def recompute(self):
        now = time.time()
        today = fl.local_date(now)
        tomorrow = fl.date_add(today, 1)
        s = self.s
        with self.lock:
            fs, vrm = self.fs, dict(self.vrm)

        if fs is not None:
            dates = sorted(d for d in fs.cum if d >= today)
            s['/Fs/Hourly'] = fl.hourly_json({d: fs.hourly(d) for d in dates}, dates)
            day = dict(fs.days)
            s['/Fs/Daily'] = fl.daily_json(day, today)
            s['/Fs/Today'] = round(day[today], 2) if today in day else None
            s['/Fs/Tomorrow'] = round(day[tomorrow], 2) if tomorrow in day else None
            rem = fs.remaining(now)
            s['/Fs/TodayRemaining'] = None if rem is None else round(rem, 2)
            s['/Fs/Power'] = fs.power(now) if today in fs.cum else None

        if vrm:
            dates = [fl.date_add(today, i) for i in range(max(1, self.cfg['vrm_hour_days']))]
            hours = fl.bucket_hours(vrm.get('hours', []), dates, 'sum')
            irr = fl.bucket_hours(vrm.get('irr', []), dates, 'max')
            days = fl.bucket_days(vrm.get('days', []))
            for d in dates:     # jours couverts en horaire : total = somme horaire (cohérent avec la courbe)
                if all(x is not None for x in hours[d]):
                    days[d] = sum(hours[d])
            s['/Vrm/Hourly'] = fl.hourly_json(hours, dates)
            s['/Vrm/Irradiance'] = fl.hourly_json(irr, dates)
            s['/Vrm/Daily'] = fl.daily_json({k: v / 1000.0 for k, v in days.items()}, today)
            s['/Vrm/Today'] = round(days[today] / 1000.0, 2) if today in days else None
            s['/Vrm/Tomorrow'] = round(days[tomorrow] / 1000.0, 2) if tomorrow in days else None
            row = hours.get(today)
            has = row is not None and any(x is not None for x in row)
            h = time.localtime(now).tm_hour
            rem = fl.remaining_from_hours(row, now) if has else None
            s['/Vrm/TodayRemaining'] = None if rem is None else round(rem, 2)
            s['/Vrm/Power'] = row[h] if has else None
            ir = irr.get(today)
            s['/Vrm/IrradianceNow'] = ir[h] if ir else None

        s['/Connected'] = int(s['/Fs/Status'] == 0 or s['/Vrm/Status'] == 0)
        return True

    # ------------------------------------------------------------- production réelle (thread GLib)
    def _sys_value(self, path):
        try:
            v = self.bus.call_blocking(SYSTEM, path, 'com.victronenergy.BusItem', 'GetValue', '', [],
                                       timeout=2)
        except dbus.exceptions.DBusException:
            return None, False
        if isinstance(v, dbus.Array):           # valeur invalide
            return None, True
        try:
            return float(v), True
        except (TypeError, ValueError):
            return None, True

    def sample_actual(self):
        tot, seen = 0.0, False
        for p in PV_PATHS:
            v, present = self._sys_value(p)
            if present:
                seen = True
            if v is not None:
                tot += v
        if seen != self.sys_ok:
            log.info("%s %s", SYSTEM, "lu" if seen else "absent : production réelle indisponible")
            self.sys_ok = seen
        now = time.time()
        self.act.sample(now, tot if seen else None)
        s = self.s
        s['/Actual/Valid'] = int(seen)
        s['/Actual/Power'] = round(tot) if seen else None
        s['/Actual/Today'] = round(self.act.today_kwh(), 2)
        s['/Actual/Hourly'] = fl.dumps({'d': [self.act.date], 'v': [[int(round(x)) for x in self.act.wh]]})
        return True

    def save_actual(self):
        if not self.cfg['act_enabled'] or self.act.date is None:
            return True
        tmp = self.cfg['act_file'] + '.new'
        try:
            with open(tmp, 'w', encoding='utf-8') as f:
                f.write(self.act.to_json())
            os.replace(tmp, self.cfg['act_file'])
        except OSError as e:
            log.warning("sauvegarde %s : %s", self.cfg['act_file'], e)
        return True


# ========================================================================== threads HTTP
class Poller(threading.Thread):
    """Requêtes HTTP hors de la boucle GLib ; résultats appliqués par GLib.idle_add."""

    def __init__(self, svc, cfg):
        super().__init__(daemon=True, name='forecast-http')
        self.svc, self.cfg = svc, cfg
        self.stop = threading.Event()
        self.next = {'fs': 0.0, 'vrm': 0.0}

    def run(self):
        day = fl.local_date(time.time())
        while not self.stop.is_set():
            now = time.time()
            d = fl.local_date(now)
            if d != day:
                day = d
                self.next = {k: min(v, now + 120) for k, v in self.next.items()}
            if self.cfg['fs_enabled'] and now >= self.next['fs']:
                self.next['fs'] = now + self.poll_fs()
            if self.cfg['vrm_enabled'] and now >= self.next['vrm']:
                self.next['vrm'] = now + self.poll_vrm()
            self.stop.wait(15)

    # -- forecast.solar : 1 requête, délai avant la suivante en retour
    def poll_fs(self):
        if not self.cfg['latitude'] or not self.cfg['longitude']:
            GLib.idle_add(self.svc.set_error, 'Fs', 1, 'latitude / longitude absentes dans config.ini')
            return 3600.0
        url = fl.fs_url(self.cfg)
        try:
            resp, _hdr = http_json(url, self.cfg['timeout'])
            data = fl.FsData(resp)
            if not data.cum:
                raise ValueError('réponse sans result.watt_hours : %s' % str(resp)[:120])
            GLib.idle_add(self.svc.set_fs, data)
            log.info("forecast.solar : %s, aujourd'hui %s kWh, limite %s/%s", data.place,
                     data.days.get(fl.local_date(time.time())), data.rl_remaining, data.rl_limit)
            return self.cfg['fs_period']
        except urllib.error.HTTPError as e:
            if e.code == 429:
                wait = 3600.0
                retry_at = e.headers.get('X-Ratelimit-Retry-At') if e.headers else None
                if retry_at:
                    try:
                        wait = max(60.0, dt.datetime.fromisoformat(retry_at).timestamp() - time.time() + 30)
                    except ValueError:
                        pass
                log.warning("forecast.solar : limite de requêtes atteinte, nouvel essai dans %d min", wait / 60)
                GLib.idle_add(self.svc.set_error, 'Fs', 2, 'limite de requêtes (429)', (0, None))
                return wait
            err = http_err(e)
        except Exception as e:
            err = http_err(e)
        log.warning("forecast.solar : %s", err)
        GLib.idle_add(self.svc.set_error, 'Fs', 1, err)
        return self.cfg['retry']

    # -- VRM : heures (prod + irradiance) et jours
    def poll_vrm(self):
        c = self.cfg
        if not c['vrm_token'] or not c['vrm_site']:
            GLib.idle_add(self.svc.set_error, 'Vrm', 1, 'token ou site VRM absent dans config.ini')
            return 3600.0
        bod = fl.day_start(time.time())
        hdr = {'X-Authorization': 'Token ' + c['vrm_token']}
        base = '{}/installations/{}/stats?'.format(c['vrm_url'], c['vrm_site'])
        hend = bod + 86400 * max(1, c['vrm_hour_days']) + 7200      # marge changement d'heure
        dend = bod + 86400 * max(1, c['vrm_days']) + 7200
        try:
            out = {}
            for key, attr, interval, end in (('hours', 'solar_yield_forecast', 'hours', hend),
                                             ('days', 'solar_yield_forecast', 'days', dend),
                                             ('irr', 'vrm_solar_irradiance_fc', 'hours', hend)):
                resp, _h = http_json(base + fl.vrm_params(attr, interval, bod, end), c['timeout'], hdr)
                if resp.get('success') is False:
                    raise ValueError('%s : %s' % (attr, str(resp.get('errors') or resp)[:120]))
                out[key] = fl.vrm_records(resp, attr)
            GLib.idle_add(self.svc.set_vrm, out)
            log.info("VRM : %d h, %d j, %d h irradiance", len(out['hours']), len(out['days']), len(out['irr']))
            return c['vrm_period']
        except Exception as e:
            err = http_err(e)
        log.warning("VRM : %s", err)
        GLib.idle_add(self.svc.set_error, 'Vrm', 1, err)
        return c['retry']


def main():
    logging.basicConfig(level=logging.INFO, format='%(levelname)s %(message)s')
    cfg = load_config(os.environ.get('DBUS_SOLARFORECAST_CONFIG', os.path.join(HERE, 'config.ini')))
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = (dbus.SessionBus(private=True) if 'DBUS_SESSION_BUS_ADDRESS' in os.environ
           else dbus.SystemBus(private=True))
    svc = ForecastService(cfg, bus)
    poller = Poller(svc, cfg)
    poller.start()
    GLib.timeout_add_seconds(30, svc.recompute)
    if cfg['act_enabled']:
        svc.sample_actual()
        GLib.timeout_add(int(cfg['act_period'] * 1000), svc.sample_actual)
        GLib.timeout_add_seconds(int(cfg['act_save']), svc.save_actual)
    loop = GLib.MainLoop()

    def _quit(*_a):
        loop.quit()
        return False
    GLib.unix_signal_add(GLib.PRIORITY_HIGH, signal.SIGTERM, _quit)
    GLib.unix_signal_add(GLib.PRIORITY_HIGH, signal.SIGINT, _quit)
    try:
        loop.run()
    finally:
        poller.stop.set()
        svc.save_actual()
        log.info("arrêt")


if __name__ == '__main__':
    main()
