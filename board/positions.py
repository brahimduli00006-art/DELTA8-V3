#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 DELTA8 contributors
# SPDX-License-Identifier: Apache-2.0
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

"""Exporter les sites du placement nextpnr au format CSV."""
import csv, sys, json
from collections import Counter
from pathlib import Path
name = sys.argv[1] if len(sys.argv)>1 else 'ia'
source = Path(f'build/{name}.placement.json')
report = json.loads(Path(f'build/{name}.report.json').read_text())
modules = json.loads(source.read_text())['modules']
cells = modules['top24' if 'top24' in modules else 'top']['cells']
rows = []
for key, cell in cells.items():
    x,y,site = cell['attributes']['NEXTPNR_BEL'].split('/')
    rows.append((int(x[1:]),int(y[1:]),site,cell['type'],key))
summary = Counter(r[3] for r in rows)
for t,a in report['utilization'].items():
    assert summary[t] == a['used'], (t,a,summary[t])
assert len({r[:3] for r in rows})==len(rows)
with open('results/positions.csv','w',newline='',encoding='utf-8') as f:
    w=csv.writer(f,delimiter=';')
    w.writerow(['X','Y','Site','Type','Instance'])
    w.writerows(sorted(rows))
print(summary,report['fmax'])
