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

"""Exerce le CLI sur un pseudo-terminal POSIX. Aucun port matériel n'est ouvert."""
import importlib.util
import os
import pty
import subprocess
import sys
import tty
from contextlib import contextmanager
import serial


@contextmanager
def simulator(binary):
    master, slave = pty.openpty()
    tty.setraw(slave)
    with subprocess.Popen([binary], stdin=master, stdout=master) as proc:
        os.close(master)
        try:
            yield os.ttyname(slave)
        finally:
            os.close(slave)
            try:
                proc.wait(timeout=8)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
                raise
        if proc.returncode != 0:
            raise RuntimeError(f"Le pont RTL a échoué, code {proc.returncode}.")


def main(driver, binary):
    for size in [5, 512, 511]:
        print(f"Test UART simulée · lot de {size}", flush=True)
        with simulator(binary) as path:
            subprocess.run([sys.executable, "-B", driver, "--port", path,
                            "--size", str(size), "--cache"], check=True, timeout=60)

    spec = importlib.util.spec_from_file_location("v3", driver)
    v3 = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(v3)
    with simulator(binary) as path, serial.Serial(path,1_000_000,timeout=5,write_timeout=5) as port:
        dev=v3.Delta8(port)
        w=[[-8,-8,-8,-8],[7,7,7,7]] + v3.W[2:]
        xs=[[-128]*4,[127]*4] + v3.SAMPLES
        dev.weights(w)
        scores=v3.evaluate(w,xs)
        for b in (None,(-2048,2047,177,-29,0,42,2047,-2048),None):
            dev.activation(b)
            ref=scores if b is None else [tuple(max(0,z+t) for z,t in zip(row,b)) for row in scores]
            for q in range(8):
                expected=[tuple(min(127,max(-128,z//(2**q))) for z in row) for row in ref]
                for request in [xs,None]:
                    if dev.quantize(request,q)!=expected:
                        raise RuntimeError(f"Écart INT8, q={q}, biais={b}")
    print("OK · tous les décalages INT8 en chargement et réutilisation, avant, pendant et après ReLU.")


if __name__=="__main__":
    main(*sys.argv[1:])
