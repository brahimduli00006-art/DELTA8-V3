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

// Pont de test POSIX vers le RTL de DELTA8 V3. Seuls CLK, RX et TX sont pilotés.
// Entrée et sortie standard connectées au maître d'un pseudo-terminal brut.
#include "Vtop.h"
#include "verilated.h"
#include <cstdio>
#include <cerrno>
#include <vector>
#include <stdexcept>
#include <unistd.h>

static void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

struct Board {
    Vtop dut;
    std::vector<unsigned char> reply;
    int phase = -1, timer = 0, byte = 0;
    Board() { run(1, 128); }
    ~Board() { dut.final(); }
    void run(int rx, int count) {
        dut.RX = rx;
        for (int i=0; i<count; ++i) {
            dut.CLK = 0; dut.eval();
            dut.CLK = 1; dut.eval();
            if (phase < 0) {
                if (!dut.TX) { phase=0; timer=18; byte=0; }
            } else if (--timer==0) {
                if (phase==8) {
                    check(dut.TX,"Bit d'arrêt TX non valide");
                    reply.push_back(byte); phase=-1;
                } else {
                    byte|=int(dut.TX)<<phase++; timer=12;
                }
            }
        }
    }
    void send(int b) {
        run(0,12);
        for(int i=0;i<8;++i) run((b>>i)&1,12);
        run(1,12);
    }
    int get(bool end=false) {
        unsigned char a=0;
        ssize_t n=read(0,&a,1);
        if (end && (n==0 || (n<0 && errno==EIO))) return -1;
        check(n==1,"Commande incomplète");
        send(a);
        return a;
    }
    void finish() {
        for(int i=0; i<4096 && reply.empty(); ++i) run(1,1);
        check(!reply.empty(),"Réponse absente");
        size_t known=0;
        do {
            known=reply.size(); run(1,160);
            check(reply.size()<=8193,"Réponse trop longue");
        } while (known!=reply.size() || phase!=-1);
        for(size_t pos=0;pos<reply.size();){
            ssize_t n=write(1,reply.data()+pos,reply.size()-pos);
            check(n>0,"Émission impossible"); pos+=n;
        }
        reply.clear();
    }
};

int main(int argc,char**argv) try {
    Verilated::commandArgs(argc,argv);
    Board b;
    size_t packets=0;
    for(;;){
        int c=b.get(true);
        if (c<0) break;
        size_t data=0;
        if (c=='W' || c=='P' || c=='S') data=16;
        else if(c=='H') data=2;
        else if(c=='B'||c=='C'||(c>>3)==12){
            int lo=b.get(); int hi=b.get();
            int n=lo+hi*256;
            check(n>=1 && n<=512,"Taille non valide");
            data=n*4;
        }
        for(size_t i=0;i<data;i++) b.get();
        b.finish(); ++packets;
    }
    fprintf(stderr,"UART simulée : %zu commandes traitées.\n",packets);
    return 0;
} catch (const std::exception& ex) {
    fprintf(stderr,"Erreur RTL : %s\n",ex.what()); return 1;
}
