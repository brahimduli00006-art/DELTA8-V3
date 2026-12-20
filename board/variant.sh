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

# Relance le routage sans resynthèse, pour comparer des placements.
set -eu
tag=${1:-ia}
seed=${2:-3}
router=${3:-router2}
p=${NEXTPNR:-yowasp-nextpnr-ice40}
freq=12
if [ "$tag" = fast ];then freq=24;fi
dest=build/${tag}_${seed}_$router
"$p" --up5k --package sg48 --threads 1 --seed "$seed" --freq "$freq" --router "$router" --pcf board/icebreaker.pcf --json build/$tag.json --asc "$dest.asc" --write "$dest.placement.json" --report "$dest.report.json" > "$dest.route.log" 2>&1 || { tail -10 "$dest.route.log"; exit 1; }
"${ICEPACK:-yowasp-icepack}" "$dest.asc" "$dest.bin"
grep -E '^Info:[[:space:]]+ICESTORM_(LC|RAM|DSP|SPRAM):|Max frequency|finished normally' "$dest.route.log"
