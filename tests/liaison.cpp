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

// Simulation à la broche, une horloge de 12 MHz. Un seul lot pour la V3.
// Les deux versions doivent livrer les mêmes 4096 résultats signés.
// L'hôte repart deux cycles après la fin de chaque bit d'arrêt de réponse.
#include "Vtop.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <deque>
#include <iostream>
#include <random>
#include <stdexcept>
using X=std::array<int,4>;
using W=std::array<X,8>;
#ifdef ANCIEN
constexpr int diviseur=104;
constexpr auto nom="V2";
#else
constexpr int diviseur=12;
constexpr auto nom="V3";
#endif
void valide(bool ok){if(!ok) throw std::runtime_error("Erreur de trame ou de résultat");}
struct Banc{
    Vtop dut;
    uint64_t ticks=0;
    std::deque<int> file;
    int phase=-1,timer=0,byte=0;
    void run(int rx,int count){
        dut.RX=rx;
        for(int i=0;i<count;++i){
            dut.CLK=0;dut.eval();dut.CLK=1;dut.eval();++ticks;
            if(phase==-1){
                if(!dut.TX){phase=0;timer=diviseur*3/2;byte=0;}
            }else if(--timer==0){
                if(phase==8){valide(dut.TX);file.push_back(byte);phase=-1;}
                else{byte|=int(dut.TX)<<phase++;timer=diviseur;}
            }
        }
    }
    void send(int a){
        run(0,diviseur);
        for(int i=0;i<8;++i)run((a>>i)&1,diviseur);
        run(1,diviseur);
    }
    int read(){
        for(int i=0;file.empty()&&i<3000;++i)run(1,1);
        valide(!file.empty());int a=file.front();file.pop_front();return a;
    }
    void end(){run(1,diviseur/2+2);valide(phase==-1&&file.empty());}
    void input(X x){for(auto a:x)send(a&255);}
    void check(const W&w,const X&x){
        for(auto row:w){
            int exact=0;
            for(int j=0;j<4;++j)exact+=row[j]*x[j];
            int low=read(),high=read();valide(((high<<8)|low)==(exact&65535));
        }
    }
};
int main(int argc,char **argv){
    Verilated::commandArgs(argc,argv);Banc b;b.run(1,120);
    std::mt19937 gen(3);W w;std::array<X,512> lot;
    for(auto &r:w)for(int &v:r)v=int(gen()&15)-8;
    for(auto &x:lot)for(int &v:x)v=int(gen()&255)-128;
    b.ticks=0;b.send('W');
    for(auto &r:w)for(int j=0;j<4;j+=2)b.send((r[j]&15)|((r[j+1]&15)<<4));
    valide(b.read()==6);b.end();auto init=b.ticks;
#ifdef ANCIEN
    for(auto &x:lot){b.send('X');b.input(x);valide((b.read()&0xe0)==0x80);b.check(w,x);b.end();}
#else
    b.send('B');b.send(0);b.send(2);
    for(auto &x:lot)b.input(x);
    valide(b.read()==0xa3);for(auto &x:lot)b.check(w,x);b.end();
#endif
    std::cout<<nom<<" | 512 vecteurs | 4096 résultats conformes | W "<<init
             <<" cycles | lot "<<(b.ticks-init)<<" cycles | total "<<b.ticks
             <<" cycles | "<<(b.ticks/12000.)<<" ms"<<std::endl;
    b.dut.final();return 0;
}
