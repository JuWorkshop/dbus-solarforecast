"""Calculs de dbus-solarforecast, sans dépendance D-Bus (testable seul).

Toutes les heures sont en heure locale du GX. Format publié :
  horaire  : {"d": ["2026-12-04", "2026-12-05"], "v": [[24 valeurs], [24 valeurs]]}
             (Wh produits dans l'heure h..h+1, ou W/m² pour l'irradiance ; null = absent)
  journalier : {"d": ["2026-12-04", ...], "v": [kWh, ...]}
"""

import datetime as dt
import json
import time


# ------------------------------------------------------------------ outils dates
def local_date(ts):
    return time.strftime('%Y-%m-%d', time.localtime(ts))


def day_start(ts):
    lt = time.localtime(ts)
    return time.mktime((lt.tm_year, lt.tm_mon, lt.tm_mday, 0, 0, 0, 0, 0, -1))


def date_add(date, n):
    d = dt.date(*map(int, date.split('-'))) + dt.timedelta(days=n)
    return d.isoformat()


def hour_bounds(date):
    """Instants (epoch) des heures locales 0..24 du jour `date` (mktime gère les changements d'heure)."""
    y, m, d = map(int, date.split('-'))
    return [time.mktime((y, m, d, h, 0, 0, 0, 0, -1)) for h in range(25)]


def parse_local(s):
    """'YYYY-MM-DD HH:MM:SS' (heure locale) -> epoch."""
    t = dt.datetime.strptime(s.strip(), '%Y-%m-%d %H:%M:%S')
    return time.mktime(t.timetuple())


def dumps(obj):
    return json.dumps(obj, separators=(',', ':'))


def r1(x):
    return None if x is None else round(x, 1)


# ------------------------------------------------------------------ forecast.solar
def fs_url(cfg):
    base = cfg['fs_url'].rstrip('/') + '/'
    if cfg['fs_apikey']:
        base += cfg['fs_apikey'] + '/'
    return base + 'estimate/{}/{}/{}/{}/{}'.format(
        cfg['latitude'], cfg['longitude'], cfg['declination'], cfg['azimuth'], cfg['kwp'])


def _interp(pts, t):
    """Interpolation linéaire dans [(t, v)] triés ; 0 avant/après."""
    if not pts or t <= pts[0][0] or t >= pts[-1][0]:
        return 0.0
    for (t0, v0), (t1, v1) in zip(pts, pts[1:]):
        if t0 <= t <= t1:
            return v0 if t1 == t0 else v0 + (v1 - v0) * (t - t0) / (t1 - t0)
    return 0.0


class FsData:
    """Réponse /estimate de forecast.solar (result.watts, watt_hours, watt_hours_day)."""

    def __init__(self, resp):
        res = resp.get('result') or {}
        self.watts = sorted((parse_local(k), float(v)) for k, v in (res.get('watts') or {}).items())
        # cumul du jour (Wh depuis le lever), par date
        self.cum = {}
        for k, v in (res.get('watt_hours') or {}).items():
            t = parse_local(k)
            self.cum.setdefault(local_date(t), []).append((t, float(v)))
        for pts in self.cum.values():
            pts.sort()
        self.days = {k[:10]: float(v) / 1000.0 for k, v in (res.get('watt_hours_day') or {}).items()}
        msg = resp.get('message') or {}
        info = msg.get('info') or {}
        rl = msg.get('ratelimit') or {}
        self.place = str(info.get('place') or '')
        self.rl_remaining = rl.get('remaining')
        self.rl_limit = rl.get('limit')

    @staticmethod
    def _cum(pts, t):
        if t >= pts[-1][0]:
            return pts[-1][1]
        if t <= pts[0][0]:
            return 0.0
        return _interp(pts, t)

    def cum_at(self, t):
        """Wh produits depuis minuit (jour de t) jusqu'à t."""
        pts = self.cum.get(local_date(t))
        return self._cum(pts, t) if pts else None

    def hourly(self, date):
        """Wh par heure locale, différence du cumul du jour aux bornes d'heure."""
        pts = self.cum.get(date)
        if not pts:
            return None
        b = hour_bounds(date)
        return [max(0, int(round(self._cum(pts, b[h + 1]) - self._cum(pts, b[h])))) for h in range(24)]

    def power(self, t):
        return round(_interp(self.watts, t))

    def remaining(self, t):
        date = local_date(t)
        pts = self.cum.get(date)
        if not pts:
            return None
        return max(0.0, (pts[-1][1] - (self.cum_at(t) or 0.0)) / 1000.0)


# ------------------------------------------------------------------ VRM
def vrm_params(attribute, interval, start, end):
    return 'type=custom&attributeCodes[]={}&interval={}&start={}&end={}'.format(
        attribute, interval, int(start), int(end))


def vrm_records(resp, attribute):
    """[[ms, valeur], ...] -> [(epoch, valeur)] (valeurs None ignorées)."""
    recs = ((resp or {}).get('records') or {}).get(attribute) or []
    out = []
    for r in recs:
        try:
            if r[1] is not None:
                out.append((float(r[0]) / 1000.0, float(r[1])))
        except (TypeError, ValueError, IndexError):
            pass
    return sorted(out)


def bucket_hours(points, dates, mode='sum'):
    """[(epoch début d'heure, valeur)] -> {date: [24]} sur les dates demandées."""
    out = {d: [None] * 24 for d in dates}
    for t, v in points:
        lt = time.localtime(t)
        d = time.strftime('%Y-%m-%d', lt)
        if d not in out:
            continue
        cur = out[d][lt.tm_hour]
        if cur is None:
            out[d][lt.tm_hour] = v
        else:
            out[d][lt.tm_hour] = cur + v if mode == 'sum' else max(cur, v)
    return out


def bucket_days(points):
    out = {}
    for t, v in points:
        d = local_date(t)
        out[d] = out.get(d, 0.0) + v
    return out


def hourly_json(per_date, dates, nd=0):
    v = []
    for d in dates:
        row = per_date.get(d)
        v.append(None if row is None else [None if x is None else round(x, nd) if nd else int(round(x))
                                            for x in row])
    keep = [i for i, row in enumerate(v) if row is not None and any(x is not None for x in row)]
    return dumps({'d': [dates[i] for i in keep], 'v': [v[i] for i in keep]})


def daily_json(per_date, today):
    dates = sorted(d for d in per_date if d >= today)
    return dumps({'d': dates, 'v': [round(per_date[d], 2) for d in dates]})


def hour_fraction_left(t):
    lt = time.localtime(t)
    return 1.0 - (lt.tm_min * 60 + lt.tm_sec) / 3600.0


def remaining_from_hours(row, t):
    """kWh restant aujourd'hui depuis t, à partir des 24 Wh horaires."""
    if not row:
        return None
    h = time.localtime(t).tm_hour
    tot = sum(x or 0 for x in row[h + 1:]) + (row[h] or 0) * hour_fraction_left(t)
    return tot / 1000.0


# ------------------------------------------------------------------ production réelle
class Actual:
    """Intègre la puissance PV mesurée en Wh par heure locale (aujourd'hui seulement)."""

    def __init__(self, gap_max=60.0):
        self.gap_max = gap_max
        self.date = None
        self.wh = [0.0] * 24
        self.last = None      # (t, W)
        self.power = None

    def sample(self, t, w):
        d = local_date(t)
        if d != self.date:
            self.date, self.wh = d, [0.0] * 24
        if w is not None and self.last is not None and self.last[1] is not None:
            dtt = t - self.last[0]
            if 0 < dtt <= self.gap_max:
                self.wh[time.localtime(t).tm_hour] += (w + self.last[1]) / 2.0 * dtt / 3600.0
        self.last = (t, w)
        self.power = w

    def today_kwh(self):
        return sum(self.wh) / 1000.0

    def to_json(self):
        return dumps({'date': self.date, 'wh': [round(x, 1) for x in self.wh]})

    def load(self, text, now):
        try:
            d = json.loads(text)
        except ValueError:
            return False
        if d.get('date') == local_date(now) and isinstance(d.get('wh'), list) and len(d['wh']) == 24:
            self.date = d['date']
            self.wh = [float(x or 0) for x in d['wh']]
            return True
        return False
