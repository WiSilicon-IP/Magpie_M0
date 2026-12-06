// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// jtag_main.cpp -- JTAG 除錯 smoke 的 Verilator harness：tb_m0_jtag 時脈 ＋ OpenOCD remote_bitbang 伺服器（TCP）。
// 寫法沿用 RV32IMC_S dv/debug/dbg_main.cpp（同一作者群的第一方程式），依 OpenOCD remote_bitbang 協定：
//   '0'..'7' 寫 {tck,tms,tdi}（bit2=tck、bit1=tms、bit0=tdi）；'R' 讀 TDO 回 '0'/'1'；
//   'r'..'u' reset、'B'/'b' LED 忽略；'Q' 結束連線。
// 每個 JTAG 寫入後跑 CLK_PER_EDGE 個 clk（DTM 以 clk 取樣 TCK，需 >= 8 倍 TCK）；沒有命令時照常跑 clk。
// 事件（stdout）：LISTEN port=、CONNECT、DISCONNECT、HART halted|running、SYSRST asserted|released、
//   TOHOST value= cycle=。OpenOCD 斷線（曾連線過）或逾時後結束，印 "RESULT done|timeout cycles=N"。
// plusargs：+port=<n> +wall=<sec>
#include "Vtb_m0_jtag.h"
#include "verilated.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <time.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

static const int CLK_PER_EDGE = 6;
static Vtb_m0_jtag *top;
static unsigned long long cycles = 0;
static int last_halted = -1, last_rst = -1;

static void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    cycles++;
    if ((int)top->hart_halted != last_halted) {
        last_halted = top->hart_halted;
        printf("HART %s cycle=%llu\n", last_halted ? "halted" : "running", cycles); fflush(stdout);
    }
    if ((int)top->sys_rst_n != last_rst) {
        last_rst = top->sys_rst_n;
        printf("SYSRST %s cycle=%llu\n", last_rst ? "released" : "asserted", cycles); fflush(stdout);
    }
    if (top->tohost_we) { printf("TOHOST value=0x%x cycle=%llu\n", top->tohost_data, cycles); fflush(stdout); }
}

static double now_s() { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    signal(SIGPIPE, SIG_IGN);
    int port = 9900; double wall = 240;
    for (int i = 1; i < argc; i++) {
        if (!strncmp(argv[i], "+port=", 6)) port = atoi(argv[i] + 6);
        else if (!strncmp(argv[i], "+wall=", 6)) wall = atof(argv[i] + 6);
    }
    top = new Vtb_m0_jtag;
    top->tck = 0; top->tms = 1; top->tdi = 0; top->reset_n = 0;
    for (int i = 0; i < 8; i++) tick();
    top->reset_n = 1;

    int ls = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1; setsockopt(ls, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a; memset(&a, 0, sizeof a);
    a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int bound = -1;
    for (int p = port; p < port + 50; p++) {
        a.sin_port = htons(p);
        if (bind(ls, (struct sockaddr *)&a, sizeof a) == 0) { bound = p; break; }
    }
    if (bound < 0 || listen(ls, 1) != 0) { printf("RESULT bind_failed cycles=0\n"); return 2; }
    printf("LISTEN port=%d\n", bound); fflush(stdout);
    fcntl(ls, F_SETFL, O_NONBLOCK);

    int cs = -1; bool seen = false;
    double t0 = now_s();
    const char *reason = "done";
    char buf[4096], out[4096];
    unsigned long long idle = 0, iter = 0;
    while (true) {
        if ((++iter & 0x3ff) == 0 && now_s() - t0 > wall) { reason = "timeout"; break; }
        if (cs < 0) {
            if (seen) break;                        // OpenOCD 已結束
            int c = accept(ls, 0, 0);
            if (c >= 0) {
                cs = c; seen = true; setsockopt(cs, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
                fcntl(cs, F_SETFL, O_NONBLOCK);
                printf("CONNECT cycle=%llu\n", cycles); fflush(stdout);
            } else { for (int i = 0; i < 256; i++) tick(); continue; }
        }
        ssize_t n = recv(cs, buf, sizeof buf, 0);
        if (n == 0) { close(cs); cs = -1; printf("DISCONNECT cycle=%llu\n", cycles); fflush(stdout); continue; }
        if (n < 0) {
            if (errno != EAGAIN && errno != EWOULDBLOCK) { close(cs); cs = -1; continue; }
            int k = idle < 1000 ? 16 : 512; idle++;
            for (int i = 0; i < k; i++) tick();
            continue;
        }
        idle = 0;
        int on = 0;
        for (ssize_t i = 0; i < n; i++) {
            char ch = buf[i];
            if (ch >= '0' && ch <= '7') {
                int v = ch - '0';
                top->tck = (v >> 2) & 1; top->tms = (v >> 1) & 1; top->tdi = v & 1;
                for (int k = 0; k < CLK_PER_EDGE; k++) tick();
            } else if (ch == 'R') {
                out[on++] = top->tdo ? '1' : '0';
                if (on == (int)sizeof out) { send(cs, out, on, 0); on = 0; }
            } else if (ch == 'Q') {
                close(cs); cs = -1; printf("DISCONNECT cycle=%llu\n", cycles); fflush(stdout); break;
            }
        }
        if (on && cs >= 0) {
            ssize_t s = 0;
            while (s < on) { ssize_t r = send(cs, out + s, on - s, 0); if (r > 0) s += r; else if (errno != EAGAIN) break; }
        }
    }
    printf("RESULT %s cycles=%llu\n", reason, cycles); fflush(stdout);
    if (cs >= 0) close(cs);
    close(ls);
    top->final();
    delete top;
    return 0;
}
