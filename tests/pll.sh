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

# Après synthèse. La source 24 MHz du banc se substitue à la PLL analogique.
set -eu
v=${VERILATOR:-verilator-cli}
y=${YOSYS:-yowasp-yosys}
mkdir -p build results
cells=${CELLS_SIM:-$(python3 -c 'import pathlib,yowasp_yosys;print(pathlib.Path(yowasp_yosys.__file__).parent/"share/ice40/cells_sim.v")')}
test -s build/fast.json || sh board/build.sh fast 7
"$y" -q -p 'read_json build/fast.json; write_verilog -noattr build/fast_map.v'
sed 's/SB_PLL40_PAD /ideal_pll /g' build/fast_map.v > build/fast_ideal.v
grep -q 'ideal_pll ' build/fast_ideal.v
"$v" --cc --exe --build -j 2 --top-module top24 --prefix Vtop --Mdir build/obj_fast_gate \
 -o ../sim_fast_gate -Wno-fatal -DNO_ICE40_DEFAULT_ASSIGNMENTS -CFLAGS "-DCACHE -DPOST -DQUANT" \
 build/fast_ideal.v "$cells" tests/ideal_pll.v tests/uart.cpp \
 >build/fast_gate.compile.log 2>&1 || { tail -18 build/fast_gate.compile.log;exit 1; }
build/sim_fast_gate > results/fast_gate.txt
cat results/fast_gate.txt
