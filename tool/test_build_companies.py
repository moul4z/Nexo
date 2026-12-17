"""python -I tool/test_build_companies.py (invented company, no network)."""
import importlib.util
import os

spec = importlib.util.spec_from_file_location('b', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build_companies.py'))
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)

f = b.field_of
assert f('DRE', '3.09', 'Lucro/Prejuízo Consolidado do Período') == 'profit'
assert f('DRE', '3.11', 'Lucro ou Prejuízo Líquido do Período') == 'profit'
assert f('DRE', '3.11.01', 'Atribuído a Sócios da Empresa Controladora') == 'profit_owners'
assert f('DRE', '3.11.02', 'Atribuído a Sócios Não Controladores') is None
assert f('DRE', '3.05', 'Resultado Antes do Resultado Financeiro e dos Tributos') == 'ebit'
assert f('DRE', '3.05', 'Resultado antes dos Tributos sobre o Lucro') is None
assert f('BPP', '2.03', 'Patrimônio Líquido Consolidado') == 'equity'
assert f('DFC', '6.03.06', 'Dividendos/Juros s/ Capital próprios pagos') == 'dividends'
assert f('DFC', '6.03.07', 'Dividendos pagos a não controladores') is None

year = {'revenue': 1000, 'ebit': 200, 'profit': 110, 'profit_owners': 100, 'equity': 620, 'minority': 20, 'debt': 300, 'cash': 50, 'dividends': -40}
now = {**year, 'revenue': 900, 'profit_owners': 90, 'equity': 700, 'cash': 100, 'dividends': -10}
before = {**year, 'revenue': 700, 'profit_owners': 70, 'dividends': -30}
yearly = {'con': {'2025-12-31': {'U': year, 'P': {**year, 'profit_owners': -5}, 'eps': 1.0}, '2023-12-31': {'U': year, 'P': year}}}
quarterly = {'con': {'2026-09-30': {'U': now, 'P': before, 'eps': 0.9}}}
s = b.summary(yearly, quarterly, (None, 100, 0))
assert (s['revenue'], s['profit'], s['dividends']) == (1200, 120, 20), s
assert (s['equity'], s['net_debt'], s['day']) == (680, 200, '2026-09-30')
assert s['on'] == 100000, 'thousands of shares, told by the profit per share'
assert (s['years'], s['profits']) == ([2022, 2025], [100, 100, -5, 100])
assert b.summary(yearly, {}, (None, 100000, 0))['profit'] == 100, 'only the year'
assert b.summary(yearly, quarterly, (None, 0, 0)) is None
assert b.summary({'con': {'2021-12-31': {'U': year}}, 'ind': yearly['con']}, {}, (None, 1, 0), '2024-12-31')['day'] == '2025-12-31', 'stopped consolidating'
bank = {k: v for k, v in year.items() if k != 'ebit'}
assert b.summary({'con': {'2025-12-31': {'U': bank}}}, {}, (None, 100000, 0))['net_debt'] is None
print('COMPANIES: ok')
