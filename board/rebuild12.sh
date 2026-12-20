#!/bin/sh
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

# Reproduire la configuration seule horloge. Conserver les chemins relatifs
# RTL d'origine afin de préserver les noms internes utilisés par la synthèse.
set -eu
mkdir -p build/rebuild12/rtl
cp board/top12.v build/rebuild12/rtl/top.v
cp rtl/v3core.v rtl/v3logic.v rtl/batch2.v rtl/coeff_store.v build/rebuild12/rtl/
y=${YOSYS:-yowasp-yosys}; p=${NEXTPNR:-yowasp-nextpnr-ice40}
(cd build/rebuild12 && "$y" -p 'read_verilog -sv -DDUAL -DCACHE -DPOST -DQUANT rtl/coeff_store.v rtl/v3logic.v rtl/batch2.v rtl/v3core.v rtl/top.v; synth_ice40 -top top -json expert.json; check -assert' >synthese.log 2>&1)
cp build/rebuild12/expert.json build/expert.json
"$p" --up5k --package sg48 --threads 1 --seed 7 --freq 12 --router router1 --pcf board/icebreaker.pcf \
  --json build/expert.json --asc build/expert.asc --write build/expert.placement.json \
  --report build/expert.report.json >build/expert.route.log 2>&1 || { tail -15 build/expert.route.log;exit 1; }
"${ICEPACK:-yowasp-icepack}" build/expert.asc build/expert.bin
cmp board/Delta8-V3.bin build/expert.bin
echo "Configuration 12 MHz identique à l’octet près."
