// Verilator harness for the waveform figures: runs the whole chip (tt_um top) from a
// stimulus file and writes a VCD. Stimulus lines:
//   spi B0 B1 ...   one host SPI frame (mode 0, SCK = clk / 8), bytes in hex
//   wait N          N clocks
//   ui MASK VAL     drive ui_in bits 3..7 (engine pins 11..15)
//   mark NAME       print "NAME <time in ns>" to stdout, used to cut the figure window
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include "Vtt_um_pemu_protocol_emulator.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static Vtt_um_pemu_protocol_emulator* top;
static VerilatedVcdC* vcd;
static uint64_t t_ns = 0;
static int ui = 0;

static void clock_cycle() {
    top->clk = 1; top->eval(); vcd->dump(t_ns); t_ns += 10;
    top->clk = 0; top->eval(); vcd->dump(t_ns); t_ns += 10;
}

static void wait_clocks(int n) { for (int k = 0; k < n; k++) clock_cycle(); }

static void set_ui(int bit, int v) {
    ui = (ui & ~(1 << bit)) | ((v & 1) << bit);
    top->ui_in = ui;
}

static void spi_frame(const std::string& hexbytes) {
    const int half = 4;
    std::istringstream in(hexbytes);
    std::string tok;
    set_ui(1, 0);
    wait_clocks(half);
    while (in >> tok) {
        int b = strtol(tok.c_str(), nullptr, 16);
        for (int k = 7; k >= 0; k--) {
            set_ui(2, (b >> k) & 1);
            wait_clocks(half);
            set_ui(0, 1);
            wait_clocks(half);
            set_ui(0, 0);
        }
    }
    wait_clocks(half);
    set_ui(1, 1);
    wait_clocks(2 * half);
}

int main(int argc, char** argv) {
    if (argc < 3) { fprintf(stderr, "usage: harness stim.txt out.vcd\n"); return 1; }
    Verilated::traceEverOn(true);
    top = new Vtt_um_pemu_protocol_emulator;
    vcd = new VerilatedVcdC;
    top->trace(vcd, 99);
    vcd->open(argv[2]);
    top->ena = 1; top->uio_in = 0; top->rst_n = 0;
    set_ui(1, 1);
    wait_clocks(5);
    top->rst_n = 1;
    wait_clocks(5);
    std::ifstream f(argv[1]);
    std::string line;
    while (std::getline(f, line)) {
        std::istringstream in(line);
        std::string cmd;
        if (!(in >> cmd)) continue;
        if (cmd == "spi") { std::string rest; std::getline(in, rest); spi_frame(rest); }
        else if (cmd == "wait") { int n; in >> n; wait_clocks(n); }
        else if (cmd == "ui") { int m, v; in >> std::hex >> m >> v; m &= 0xF8; ui = (ui & ~m) | (v & m); top->ui_in = ui; }
        else if (cmd == "mark") { std::string name; in >> name; printf("%s %llu\n", name.c_str(), (unsigned long long)t_ns); }
    }
    vcd->close();
    top->final();
    return 0;
}
