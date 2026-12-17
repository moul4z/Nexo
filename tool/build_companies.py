"""Sums up the public balance sheets of the listed companies (CVM open data)
in one small file for "Filtrar empresas".

    python tool/build_companies.py OUT.json [FOLDER_WITH_THE_ZIPS]

Amounts in thousands of reais. Prices are not here: the app reads the
closing file of the B3 by itself. Standard library only.
"""
import csv
import datetime
import io
import json
import os
import re
import sys
import unicodedata
import urllib.request
import zipfile

BASE = 'https://dados.cvm.gov.br/dados/CIA_ABERTA/DOC'
TICKER = re.compile(r'^([A-Z][A-Z0-9]{3})(3|4|5|6|7|8|11)$')

# Filled in wrong by the company in the CVM form (a number, another code or
# an end date), checked against the price file of the B3 in 12/2026.
ROOTS = {
    '03.853.896/0001-40': 'MBRF',
    '08.902.291/0001-15': 'CMIN',
    '30.306.294/0001-45': 'BPAC',
    '33.042.730/0001-04': 'CSNA',
    '45.242.914/0001-05': 'CEAB',
}


def plain(text):
    text = unicodedata.normalize('NFD', text or '')
    return ''.join(c for c in text if unicodedata.category(c) != 'Mn').lower().strip()


class Source:
    def __init__(self, folder):
        self.folder = folder

    def open(self, kind, year):
        name = f'{kind.lower()}_cia_aberta_{year}.zip'
        path = os.path.join(self.folder, name)
        if not os.path.exists(path):
            request = urllib.request.Request(f'{BASE}/{kind}/DADOS/{name}', headers={'User-Agent': 'Mozilla/5.0'})
            with urllib.request.urlopen(request, timeout=300) as answer, open(path + '.part', 'wb') as out:
                out.write(answer.read())
            os.replace(path + '.part', path)
        return zipfile.ZipFile(path)


def rows(archive, name):
    if name not in archive.namelist():
        return
    with archive.open(name) as raw:
        yield from csv.DictReader(io.TextIOWrapper(raw, 'latin1', newline=''), delimiter=';', quoting=csv.QUOTE_NONE)


def field_of(statement, code, text):
    """Which number of the summary a line is, or None. Banks and insurers use
    other codes, so the description decides together with the depth."""
    t = plain(text)
    depth = code.count('.')
    if statement == 'DRE':
        if code == '3.01':
            return 'revenue'
        if depth == 1 and t.startswith('resultado antes do resultado financeiro'):
            return 'ebit'
        if depth == 1 and re.match(r'lucro( |/|\().*prejuizo.* do periodo', t) or depth == 1 and t.startswith('lucro/prejuizo consolidado'):
            return 'profit'
        if depth == 2 and 'atribuid' in t and 'nao control' not in t and 'control' in t:
            return 'profit_owners'
    elif statement == 'BPP':
        if depth == 1 and t.startswith('patrimonio liquido'):
            return 'equity'
        if depth == 2 and 'nao controladores' in t:
            return 'minority'
        if code in ('2.01.04', '2.02.01') and 'emprestimos' in t:
            return 'debt'
    elif statement == 'BPA':
        if code in ('1.01.01', '1.01.02'):
            return 'cash'
    elif statement == 'DFC':
        if depth == 2 and code.startswith('6.03.') and DIVIDENDS.search(t) and not MINORITY.search(t):
            return 'dividends'
    return None


FLOWS = {'DRE', 'DFC'}
DIVIDENDS = re.compile(r'dividend|jcp|juros (sobre|s/).*capital|pagamento de proventos|remuneracao.*acionistas')
MINORITY = re.compile(r'nao controlador|minoritari|recebid')


def read(archive, kind, year, out):
    """out[cnpj][scope][(end day, 'U' or 'P')][field] = amount, from the last
    version of each document. Flows keep the period since the year began."""
    for scope in ('con', 'ind'):
        for statement, files in (('DRE', ['DRE']), ('BPA', ['BPA']), ('BPP', ['BPP']), ('DFC', ['DFC_MI', 'DFC_MD'])):
            for file in files:
                # A restated document replaces the first one, whole.
                version, kept = {}, {}
                for r in rows(archive, f'{kind.lower()}_cia_aberta_{file}_{scope}_{year}.csv'):
                    field = field_of(statement, r['CD_CONTA'], r['DS_CONTA'])
                    if field is None and not (statement == 'DRE' and r['CD_CONTA'] == '3.99.01.01'):
                        continue
                    if r['MOEDA'] != 'REAL':
                        continue
                    try:
                        value = float(r['VL_CONTA'])
                    except ValueError:
                        continue
                    doc = (r['CNPJ_CIA'], r['DT_REFER'])
                    v = int(r['VERSAO'])
                    if v < version.get(doc, 0):
                        continue
                    if v > version.get(doc, 0):
                        version[doc] = v
                        kept[doc] = {}
                    order = 'U' if r['ORDEM_EXERC'].startswith('Ú') or r['ORDEM_EXERC'].upper().startswith('ULT') else 'P'
                    if field is None:
                        # Profit per share, in reais: only checks the number of shares.
                        if order == 'U' and value:
                            kept[doc].setdefault(('eps', 'eps', r['DT_INI_EXERC']), {}).setdefault(r['CD_CONTA'], value)
                        continue
                    scale = 1 if r['ESCALA_MOEDA'] == 'MIL' else 0.001
                    key = (order, field, r.get('DT_INI_EXERC') or '')
                    if field == 'dividends':
                        value = min(value, 0)  # What came in is not what was paid.
                    kept[doc].setdefault(key, {})[r['CD_CONTA']] = value * scale
                for (cnpj, day), found in kept.items():
                    target = out.setdefault(cnpj, {}).setdefault(scope, {})
                    starts = {}
                    for key in found:
                        starts.setdefault(key[0], set()).add(key[2])
                    for key, codes in found.items():
                        order, field, start = key
                        # A quarter and the year so far come together.
                        if statement in FLOWS and start != min(starts[order]):
                            continue
                        if order == 'eps':
                            target.setdefault(day, {})['eps'] = next(iter(codes.values()))
                            continue
                        target.setdefault(day, {}).setdefault(order, {})[field] = sum(codes.values())


def latest(archive, kind, year):
    """The number of shares (without the treasury) by company, newest day."""
    out = {}
    for r in rows(archive, f'{kind.lower()}_cia_aberta_composicao_capital_{year}.csv'):
        key = (r['DT_REFER'], int(r['VERSAO']))
        if key < out.get(r['CNPJ_CIA'], (('', 0),))[0]:
            continue
        try:
            on = int(r['QT_ACAO_ORDIN_CAP_INTEGR'] or 0) - int(r['QT_ACAO_ORDIN_TESOURO'] or 0)
            pn = int(r['QT_ACAO_PREF_CAP_INTEGR'] or 0) - int(r['QT_ACAO_PREF_TESOURO'] or 0)
        except ValueError:
            continue
        out[r['CNPJ_CIA']] = (key, on, pn)
    return out


def registry(archive, year):
    """Root of the tickers (PETR) and sector of each company on the exchange.
    The classes come from the price file: the companies type them wrong."""
    out = {}
    for r in rows(archive, f'fca_cia_aberta_valor_mobiliario_{year}.csv'):
        code = (r['Codigo_Negociacao'] or '').strip().upper()
        if not TICKER.match(code) or plain(r['Mercado']) != 'bolsa' or (r['Data_Fim_Negociacao'] or '').strip():
            continue
        what = plain(r['Valor_Mobiliario'])
        if not what.startswith(('acoes', 'unit', 'certificado')):
            continue
        roots = out.setdefault(r['CNPJ_Companhia'], {'roots': {}})['roots']
        root = code[:4]
        roots[root] = max(roots.get(root, ''), r['Data_Inicio_Negociacao'] or '')
    for cnpj, root in ROOTS.items():
        out[cnpj] = {'roots': {root: ''}}
    for r in rows(archive, f'fca_cia_aberta_geral_{year}.csv'):
        if r.get('CNPJ_Companhia') in out:
            c = out[r['CNPJ_Companhia']]
            c['sector'] = (r.get('Setor_Atividade') or '').strip()
            c['name'] = (r.get('Nome_Empresarial') or '').strip()
    return out


def owners(fields, whole, minority=None):
    """The share of the owners of the company, without the minority."""
    if whole == 'profit':
        return fields.get('profit_owners') or fields.get('profit')
    equity = fields.get('equity')
    return None if equity is None else equity - fields.get('minority', 0)


def summary(yearly, quarterly, shares, oldest=''):
    """One company: the last 12 months, the last balance and the profit of
    up to five years. None without the essentials."""
    for scope in ('con', 'ind'):
        years, quarters = yearly.get(scope, {}), quarterly.get(scope, {})
        closed = {}
        for day, d in years.items():
            for order, back in (('U', 0), ('P', 1)):
                if d.get(order):
                    closed.setdefault(int(day[:4]) - back, d[order]) if back else closed.__setitem__(int(day[:4]), d[order])
        # A company that stopped consolidating keeps old years there.
        if not closed or max(years) < oldest:
            continue
        last_day = max(years)
        base = years[last_day].get('U') or {}
        newer = max((d for d in quarters if d > last_day), default=None)
        now = quarters[newer].get('U', {}) if newer else base
        before = quarters[newer].get('P', {}) if newer else {}

        def flow(get):
            year = get(base)
            if not newer:
                return year
            a, b = get(now), get(before)
            return None if year is None or a is None or b is None else year + a - b

        profit = flow(lambda f: owners(f, 'profit'))
        equity = owners(now, 'equity')
        if profit is None or equity is None:
            continue
        on, pn = shares[1], shares[2]
        eps = (quarters[newer] if newer else years[last_day]).get('eps')
        told = owners(now, 'profit')
        if eps and told and on + pn > 0:
            # Some companies inform thousands of shares.
            ratio = told * 1000 / eps / (on + pn)
            if 700 < ratio < 1400:
                on, pn = on * 1000, pn * 1000
        if on + pn > 0 and equity * 1000 / (on + pn) > 1000:
            # Nor the profit per share says it: no listed share has R$ 1.000 of equity.
            on, pn = on * 1000, pn * 1000
        if on + pn <= 0:
            return None
        whole = lambda v: None if v is None else round(v)
        ordered = sorted(closed)[-5:]
        financial = flow(lambda f: f.get('ebit')) is None
        told_dividends = any('dividends' in f for f in (base, now, before))
        dividends = flow(lambda f: -f.get('dividends', 0)) if told_dividends else None
        return {
            'day': newer or last_day,
            'on': on, 'pn': pn,
            'revenue': whole(flow(lambda f: f.get('revenue'))),
            'ebit': whole(flow(lambda f: f.get('ebit'))),
            'profit': whole(profit),
            'equity': whole(equity),
            # For a bank the debt is its raw material, not a risk measure.
            'net_debt': None if financial else whole(now.get('debt', 0) - now.get('cash', 0)),
            # Paid in cash; None when the company has no line for it.
            'dividends': None if dividends is None else whole(max(0, dividends)),
            'years': [ordered[0], ordered[-1]],
            'revenues': [whole(closed[y].get('revenue')) for y in ordered],
            'profits': [whole(owners(closed[y], 'profit')) for y in ordered],
        }
    return None


def build(source, today):
    year = today.year
    yearly, quarterly = {}, {}
    last = None
    for y in (year, year - 1):  # The yearly document comes until March.
        archive = source.open('DFP', y)
        read(archive, 'DFP', y, yearly)
        last = last or y
    for y in (year - 3, year - 5):  # Each one brings its year and the one before.
        read(source.open('DFP', y), 'DFP', y, yearly)
    capital = latest(source.open('DFP', year - 1), 'DFP', year - 1)
    for y in (year - 1, year):
        try:
            archive = source.open('ITR', y)
        except OSError:
            continue  # January: the file of the year does not exist yet.
        read(archive, 'ITR', y, quarterly)
        for cnpj, found in latest(archive, 'ITR', y).items():
            if found[0] > capital.get(cnpj, (('', 0),))[0]:
                capital[cnpj] = found
    try:
        listed = registry(source.open('FCA', year), year)
    except OSError:
        listed = {}
    if len(listed) < 50:
        listed = registry(source.open('FCA', year - 1), year - 1)
    companies = []
    oldest = f'{year - 2}-12-31'
    for cnpj, who in listed.items():
        if cnpj not in yearly or cnpj not in capital:
            continue
        s = summary(yearly[cnpj], quarterly.get(cnpj, {}), capital[cnpj], oldest)
        if s is None:
            continue
        companies.append({'name': who.get('name', ''), 'sector': who.get('sector', ''),
                          # After a change of name, the newest.
                          'root': max(who['roots'], key=who['roots'].get), **s})
    companies.sort(key=lambda c: c['name'])
    return {'source': 'CVM, dados abertos (DFP, ITR e FCA)', 'built': today.isoformat(), 'unit': 'R$ mil', 'companies': companies}


def main():
    out, folder = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else '.'
    os.makedirs(folder, exist_ok=True)
    data = build(Source(folder), datetime.date.today())
    # Fewer than this means the CVM changed the files: keep the last good one.
    if len(data['companies']) < 200:
        sys.exit(f"only {len(data['companies'])} companies: not written")
    with open(out, 'w', encoding='utf8', newline='\n') as f:
        json.dump(data, f, ensure_ascii=False, separators=(',', ':'))
    print(len(data['companies']), 'companies,', os.path.getsize(out), 'bytes')


if __name__ == '__main__':
    main()
