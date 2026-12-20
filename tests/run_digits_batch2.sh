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

# Exécuter depuis la racine du kit. Aucun accès à une carte.
set -eu
v=${VERILATOR:-verilator-cli}
py=${PYTHON:-python3}
rtl=${RTL_DIR:-rtl}
engine=${ENGINE_DIR:-$rtl}
mkdir -p build results
"$v" --cc --exe --build -j 2 --top-module batch2 --Mdir build/obj_batch2 \
  -o ../sim_digits_batch2 -Wall -Wno-UNUSEDSIGNAL -DPOST "$rtl/v3core.v" "$rtl/v3logic.v" \
  "$engine/batch2.v" tests/stream_batch2.cpp >build/cc_digits_batch2.log 2>&1 || \
    { tail -25 build/cc_digits_batch2.log; exit 1; }
"$py" tests/digits_batch2.py --sim build/sim_digits_batch2 >results/digits_batch2.txt
cat results/digits_batch2.txt
