// SPDX-FileCopyrightText: 2026 DELTA8 contributors
// SPDX-License-Identifier: Apache-2.0
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// Banc fonctionnel de v3core. Le cycle d'acceptation est numéroté t.
// Une sortie au front t + L a une latence L. Un lot inclut le cycle t.
#include "Vv3core.h"
#include "verilated.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <iostream>
#include <limits>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>

using X = std::array<int, 4>;
using W = std::array<int, 32>;
using Y = std::array<int, 8>;
using Count = std::uint64_t;

static void check(bool ok, const std::string& what) {
    if (!ok) throw std::runtime_error(what);
}
static Y reference(const W& w, const X& x) {
    Y y{};
    for (int j=0; j<8; ++j)
        for (int i=0; i<4; ++i)
            y[j] += w[4*j+i] * x[i];
    return y;
}
static X random_x(std::mt19937& rng) {
    X x{};
    for (int& a : x) a = int(rng() % 256) - 128;
    return x;
}
static W random_w(std::mt19937& rng) {
    W w{};
    for (int& a : w) a = int(rng() % 16) - 8;
    return w;
}
struct Pending { Count t; X x; Y y; };

struct Bench {
    Vv3core dut;
    W w{};
    bool loaded = false, stream = false;
    Count now = 0, checked = 0, accepted = 0, aborted = 0, loads = 0;
    Count min_latency = std::numeric_limits<Count>::max(), max_latency = 0;
    Count previous_accept = 0, adjacent = 0, peak = 0;
    std::deque<Pending> queue;
    // Une garde de simulation, indépendante du résultat observé.
    static constexpr Count timeout = 256;

    explicit Bench(bool echo=false) : stream(echo) {
        dut.clk = 0;
        dut.start = dut.rst = dut.load_w = 0;
        dut.x = 0;
        for (int k=0; k<4; ++k) dut.weights[k] = 0;
        dut.eval();
    }
    ~Bench() { dut.final(); }

    [[noreturn]] void error(const std::string& msg) const {
        throw std::runtime_error("Front " + std::to_string(now) + " / " + msg);
    }
    void verify() {
        if (queue.empty()) error("done sans requête en attente");
        const auto p = queue.front();
        queue.pop_front();
        const Count latency = now - p.t;
        Y actual{};
        for (int r=0; r<8; ++r) {
            int z = (dut.y[r/2] >> (16*(r%2))) & 0xffffU;
            if (z >= 32768) z -= 65536;
            if (z != p.y[r]) {
                std::ostringstream s;
                s << "requête au front " << p.t << ", ligne " << r
                  << ", obtenu " << z << ", attendu " << p.y[r]
                  << ", x =";
                for (auto a : p.x) s << ' ' << a;
                s << ", poids =";
                for (int k=0; k<4; ++k) s << ' ' << w[4*r+k];
                error(s.str());
            }
            actual[r] = z;
        }
        ++checked;
        min_latency = std::min(min_latency, latency);
        max_latency = std::max(max_latency, latency);
        if (stream) {
            for (int v : actual) std::cout << v << ' ';
            std::cout << "0 " << latency << '\n';
        }
    }

    // Les bus non utilisés changent afin de détecter une lecture tardive.
    void edge(bool reset=false, const W* weight=nullptr, const X* vec=nullptr) {
        ++now;
        dut.clk = 0;
        dut.rst = reset;
        dut.load_w = weight != nullptr;
        dut.start = vec != nullptr;
        for (int k=0; k<4; ++k)
            dut.weights[k] = weight ? 0u : (0x76543210U ^ std::uint32_t((now+k)*0x9e3779b9U));
        if (weight) {
            for (int i=0; i<32; ++i) {
                int a = (*weight)[i];
                check(a>=-8 && a<=7,"poids hors INT4");
                dut.weights[i/8] |= (std::uint32_t(a) & 15u) << (4*(i%8));
            }
        }
        dut.x = vec ? 0u : std::uint32_t(now*0x1234567bU);
        if (vec) {
            for (int i=0; i<4; ++i) {
                int a = (*vec)[i];
                check(a>=-128 && a<=127,"entrée hors INT8");
                dut.x |= (std::uint32_t(a) & 255u) << (8*i);
            }
        }
        dut.eval();
        if (reset) {
            aborted += queue.size();
            queue.clear();
            loaded = false;
        } else if (weight) {
            if (!queue.empty()) error("chargement avant vidage du circuit");
            w = *weight;
            loaded = true;
            ++loads;
        } else if (vec) {
            if (dut.busy || !loaded) error("lancement interdit");
            queue.push_back({now, *vec, reference(w, *vec)});
            if (previous_accept && previous_accept+1 == now) ++adjacent;
            previous_accept = now;
            ++accepted;
        }
        dut.clk = 1; dut.eval();
        if (reset) {
            if (dut.done) error("done pendant reset");
        } else if (dut.done) {
            verify();
        }
        peak = std::max<Count>(peak, queue.size());
        if (!queue.empty() && now-queue.front().t >= timeout)
            error("résultat manquant, attente de 256 cycles");
        dut.clk = 0;
        dut.rst = dut.load_w = dut.start = 0;
        dut.eval();
    }
    void pause(int n) { for (int i=0; i<n; ++i) edge(); }
    void reset() {
        X x = {-128,126,1,-32};
        // Un start simultané au reset ne doit engendrer aucune réponse.
        edge(true, nullptr, &x);
    }
    void idle() {
        const Count t = now;
        while (dut.busy || !queue.empty()) {
            if (now-t >= timeout) error("blocage lors de la vidange");
            edge();
        }
    }
    void load(const W& weights) {
        idle();
        // Lors du test périodique de priorité, le chargement doit primer sur start.
        X ignored = {17,-23,127,-128};
        edge(false,&weights,(!stream && loads%13 == 0) ? &ignored : nullptr);
    }
    void send(const X& x) {
        const Count t = now;
        while (dut.busy) {
            if (now-t >= timeout) error("busy reste actif");
            edge();
        }
        edge(false,nullptr,&x);
    }
    void finish() {
        idle();
        pause(int(timeout));
        if (dut.busy || dut.done || !queue.empty() || checked+aborted != accepted)
            error("bilan des requêtes incohérent");
    }
};

static void stream_test() {
    Bench b(true);
    b.reset();
    char cmd;
    while (std::cin >> cmd) {
        if (cmd == 'W') {
            W w{};
            for (int& v : w) check(bool(std::cin >> v), "commande W incomplète");
            b.load(w);
        } else if (cmd == 'X' || cmd == 'D') {
            X x{};
            for (int& v : x) check(bool(std::cin >> v), "vecteur incomplet");
            b.send(x);
        } else throw std::runtime_error("commande inconnue");
    }
    b.idle();
    std::cerr << "Flux V3 | " << b.checked << " vecteurs | " << b.loads
              << " matrices | " << b.now-1 << " cycles, chargements et vidanges inclus, hors reset\n";
    b.finish();
}

static void verify_rtl() {
    Bench b;
    b.reset();
    b.pause(4);
    std::mt19937 rng(20261220);
    W w{};
    // Les 16 motifs aux deux extrémités INT4 sont opposés aux 16 motifs
    // aux deux extrémités INT8. Inclut quatre fois (-8) × (-128) = 4096.
    for (int mask=0; mask<16; ++mask) {
        for (int row=0; row<8; ++row)
            for (int col=0; col<4; ++col)
                w[4*row+col] = ((mask^row)>>col)&1 ? 7 : -8;
        b.load(w);
        for (int bits=0; bits<16; ++bits) {
            X x{};
            for (int k=0; k<4; ++k) x[k] = bits&(1<<k) ? 127 : -128;
            b.send(x);
        }
    }
    b.idle();
    std::cout << "Extrêmes INT4 et INT8 | " << b.checked << " vecteurs conformes\n";

    // Pour chaque position de multiplication, les 16 poids rencontrent
    // chacun 256 entrées. Les trois autres entrées sont nulles.
    Count start = b.checked;
    for (int col=0; col<4; ++col) {
        for (int k=0; k<16; ++k) {
            w.fill(0);
            for (int row=0; row<8; ++row) w[4*row+col] = ((k+row)%16)-8;
            b.load(w);
            for (int v=-128; v<=127; ++v) {
                X x{};
                x[col] = v;
                b.send(x);
            }
        }
    }
    b.idle();
    check(b.checked-start == 4*16*256,"couverture des couples insuffisante");
    std::cout << "Multiplications isolées | 4 096 couples par position, 32 positions | "
              << b.checked-start << " vecteurs conformes\n";

    // Variations de durée et de charge du pipeline. Vider uniquement
    // avant de remplacer la matrice, sans supposer une latence fixe.
    start = b.checked;
    for (int batch=0; batch<500; ++batch) {
        w = random_w(rng);
        b.load(w);
        X x{};
        for (int n=0; n<100; ++n) {
            if (n%7 != 0) x = random_x(rng);
            if (n%13 == 0) x.fill(0);
            if (n%3 == 0) b.pause(int(rng()%6));
            b.send(x);
        }
        b.pause(int(rng()%12));
    }
    b.idle();
    std::cout << "Pauses et reprises | 500 matrices | " << b.checked-start
              << " vecteurs conformes\n";

    // Interrompre des rafales de longueurs variées puis rechercher un
    // done résiduel, avant et après le chargement d'une autre matrice.
    for (int n=1; n<=24; ++n) {
        b.load(random_w(rng));
        for (int k=0; k<n; ++k) b.send(random_x(rng));
        b.reset();
        if ((n%2) == 0) b.pause(10);
        b.load(random_w(rng));
        b.send({-128,127,-1,1});
        b.send({1,0,-3,-128});
        b.idle();
    }
    std::cout << "24 resets en rafale | " << b.aborted
              << " requêtes en vol annulées | reprises conformes\n";

    for (int scenario=0; scenario<3; ++scenario) {
        X x = {32,-54,59,96};
        const auto t = b.now;
        const auto c = b.checked;
        const auto a = b.adjacent;
        b.load(random_w(rng));
        for (int n=0; n<10000; ++n) {
            if (scenario == 0) x = random_x(rng);
            if (scenario == 1)
                for (int& v : x) v=std::clamp(v+int(rng()%3)-1, -128, 127);
            b.send(x);
        }
        b.idle();
        check(b.checked-c == 10000, "taille de lot incorrecte");
        std::cout << (scenario==0 ? "Aléatoire" : (scenario==1 ? "Variations ±1 ou 0" : "Constant"))
                  << " | 10 000 vecteurs | " << b.now-t
                  << " cycles avec 1 chargement et vidange | " << b.adjacent-a
                  << "/9999 paires acceptées sur deux fronts consécutifs\n";
    }
    b.finish();
    std::cout << "Latence acceptation → done (écart de fronts) | min " << b.min_latency
              << " | max " << b.max_latency << " cycles | maximum en vol après front " << b.peak << '\n';
    std::cout << "OK | " << b.checked << " vecteurs | " << 8*b.checked
              << " résultats INT16 conformes | " << b.loads
              << " chargements | " << b.aborted << " annulations exclues du total vérifié\n";
}

int main(int argc, char** argv) try {
    Verilated::commandArgs(argc,argv);
    if (argc==2 && std::string(argv[1])=="--stream") stream_test();
    else if (argc==1 || (argc==2 && std::string(argv[1])=="--test")) verify_rtl();
    else throw std::runtime_error("options acceptées : --test ou --stream");
    return 0;
} catch (const std::exception& e) {
    std::cerr << "ÉCHEC / " << e.what() << '\n';
    return 1;
}
