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

# Simulations logiques, sans accès à une carte.
set -eu
mkdir -p build results
v=${VERILATOR:-verilator-cli}
y=${YOSYS:-yowasp-yosys}
variant=${2:-expert}
case "$variant" in
  expert) qt="-DQUANT";;
  ia) qt="";;
  *) exit 2;;
esac
case "${1:-rtl}" in
 rtl) name=uart_$variant; files="$qt -DDUAL -DCACHE -DPOST rtl/v3core.v rtl/v3logic.v rtl/coeff_store.v rtl/batch2.v rtl/top.v"; options="--full --store"; flags="-Wall -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT";;
 gates)
   name=gates_$variant; options=""; flags="-Wno-fatal -DNO_ICE40_DEFAULT_ASSIGNMENTS"
   cells=${CELLS_SIM:-$(python3 -c 'import pathlib,yowasp_yosys;print(pathlib.Path(yowasp_yosys.__file__).parent/"share/ice40/cells_sim.v")')}
   test -s build/$variant.json || sh board/build.sh "$variant"
   "$y" -q -p "read_json build/$variant.json; write_verilog -noattr build/${variant}_map.v"
   files="build/${variant}_map.v $cells"
   ;;
 *) exit 2;;
esac
"$v" --cc --exe --build -j 2 --top-module top --Mdir build/obj_$name \
 -o ../sim_$name $flags -CFLAGS "-DCACHE -DPOST $qt" $files tests/uart.cpp \
 >build/$name.compile.log 2>&1 || { tail -30 build/$name.compile.log; exit 1; }
build/sim_$name $options >results/$name.txt
cat results/$name.txt
