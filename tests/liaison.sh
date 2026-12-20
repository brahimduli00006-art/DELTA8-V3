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

set -eu
v=${VERILATOR:-verilator-cli}
mkdir -p build results
for tag in v2 v3; do
 if [ "$tag" = v2 ];then
    rtl="-DEVENTS tests/reference_v2/event8.v tests/reference_v2/top.v"; defs="-DANCIEN"
 else
    rtl="-DDUAL -DCACHE -DPOST -DQUANT rtl/v3core.v rtl/v3logic.v rtl/coeff_store.v rtl/batch2.v rtl/top.v"; defs="-DNOUVEAU"
 fi
 "$v" --cc --exe --build -j 2 --top-module top --Mdir "build/obj_link_$tag" \
    -o "../link_$tag" -CFLAGS "$defs" $rtl tests/liaison.cpp >"build/clock_$tag.log" 2>&1 || { tail -25 "build/clock_$tag.log";exit 1; }
 "build/link_$tag" >"results/liaison_$tag.txt"
 cat "results/liaison_$tag.txt"
done
