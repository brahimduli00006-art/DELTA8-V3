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

# Depuis la racine du projet sur Linux, lancer sh tests/uart_link.sh
set -eu
root=${1:-$PWD}
src=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
mkdir -p build
v=${VERILATOR:-verilator-cli}
"$v" --cc --exe --build -j 2 -Wno-fatal --top-module top -DDUAL -DCACHE -DPOST -DQUANT \
    --Mdir build/obj_link -o ../sim_link \
    "$root/rtl/top.v" "$root/rtl/batch2.v" "$root/rtl/coeff_store.v" \
    "$root/rtl/v3logic.v" "$root/rtl/v3core.v" "$src/uart_link.cpp" >build/link.log 2>&1 || { tail -24 build/link.log; exit 1; }
python -B "$src/uart_link.py" "$root/host/v3.py" build/sim_link
