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

# Compiler depuis la racine. Aucun accès à une carte.
set -eu
mode=${1:-expert}
case "$mode" in
  fast|expert) seed=${2:-7};;
  *) seed=${2:-1};;
esac
y=${YOSYS:-yowasp-yosys}; p=${NEXTPNR:-yowasp-nextpnr-ice40}; pack=${ICEPACK:-yowasp-icepack}
design=top
freq=12
case "$mode" in
  fast) extra="-DDUAL -DCACHE -DPOST -DQUANT -DCLOCK24 rtl/coeff_store.v rtl/v3logic.v rtl/batch2.v rtl/top24.v";design=top24;freq=24;;
  expert) extra="-DDUAL -DCACHE -DPOST -DQUANT rtl/coeff_store.v rtl/v3logic.v rtl/batch2.v";;
  ia) extra="-DDUAL -DCACHE -DPOST rtl/coeff_store.v rtl/v3logic.v rtl/batch2.v";;
  max) extra="-DDUAL -DCACHE rtl/coeff_store.v rtl/v3logic.v rtl/batch2.v";;
  dual) extra="-DDUAL rtl/v3logic.v rtl/batch2.v";;
  single) extra="rtl/batch.v";;
  *) echo "Modes fast, expert, ia, max, dual ou single" >&2;exit 2;;
esac
mkdir -p build results
prefix=build/$mode
"$y" -p "read_verilog -sv $extra rtl/v3core.v rtl/top.v; synth_ice40 -top $design -json $prefix.json; check -assert" > "$prefix.log" 2>&1 || { tail -20 "$prefix.log"; exit 1; }
router=${3:-router1}
"$p" --router "$router" --up5k --package sg48 --threads 1 --seed "$seed" --freq "$freq" --pcf board/icebreaker.pcf --json "$prefix.json" --asc "$prefix.asc" --write "$prefix.placement.json" --report "$prefix.report.json" >"$prefix.route.log" 2>&1 || { tail -32 "$prefix.route.log"; exit 1; }
"$pack" "$prefix.asc" "$prefix.bin"
grep -E '^Info:[[:space:]]+ICESTORM_(LC|RAM|DSP|SPRAM):|Max frequency|finished normally' "$prefix.route.log"
