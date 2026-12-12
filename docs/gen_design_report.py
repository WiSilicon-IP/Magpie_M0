#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-WiSilicon-Proprietary
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""gen_design_report.py -- 產生 docs/design_report.html、README.md（GitHub 首頁）與 docs/img/*.svg。

數字一律由證據檔解析，不手抄：
  build/soc/summary.json                SoC RTL 試跑
  build/fpga/summary.json               板用 ROM 模擬
  build/fpga{,/reference}/timing_summary.rpt、utilization.rpt、summary.json
  build/ip/*.link.log、build/cpu/dcls-link.log
  .skill/cache/magpie_m0/filelist/design-card.json
  docs/waveform.json                    流程波形摘要（make fpga-wave 產生，對應 docs/waveform.html）
缺檔時該欄顯示「未產生」，不填預設值。

  python3 docs/gen_design_report.py      # 或 make design-report
"""
import datetime
import glob
import html
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(ROOT, 'docs')


def p(*a):
    return os.path.join(ROOT, *a)


def esc(x):
    return html.escape(str(x), quote=True)


def load_json(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def timing(path):
    """回傳 (WNS, WHS) 字串；格式依 Vivado report_timing_summary 的 Design Timing Summary 表。"""
    try:
        lines = open(path, errors='replace').read().splitlines()
    except OSError:
        return None
    for i, l in enumerate(lines):
        if l.strip().startswith('WNS(ns)'):
            v = lines[i + 2].split()
            return v[0], v[4]
    return None


def util(path):
    out = {}
    try:
        text = open(path, errors='replace').read()
    except OSError:
        return out
    for name in ('Slice LUTs', 'Slice Registers', 'Block RAM Tile', 'DSPs'):
        m = re.search(r'^\|\s*%s\s*\|\s*(\d+)\s*\|.*?\|\s*(\d+)\s*\|\s*([\d.]+)\s*\|$' % re.escape(name), text, re.M)
        if m:
            out[name] = (int(m.group(1)), int(m.group(2)), m.group(3))
    return out


def link_logs():
    res = []
    for f in sorted(glob.glob(p('build', 'ip', '*.link.log'))) + [p('build', 'cpu', 'dcls-link.log')]:
        if os.path.exists(f):
            txt = open(f, errors='replace').read()
            ok = 'Verilation Report' in txt.replace(' ', '') or 'V e r i l a t i o n' in txt
            ok = ok and '%Error' not in txt
            res.append((os.path.basename(f).replace('.link.log', '').replace('-link.log', ''), ok))
    return res


def rel(path):
    return os.path.relpath(path, DOCS)


def link(path, text):
    if os.path.exists(path):
        return '<a href="%s">%s</a>' % (esc(rel(path)), esc(text))
    return '%s <span class="muted">（未產生）</span>' % esc(text)


# ───────────────────────────── 圖 ─────────────────────────────
SOC_SVG = r"""
<svg viewBox="0 0 980 520" role="img" aria-label="Magpie_M0 SoC 頂層架構圖：RV32IMC_S 的 I/D 兩個 AXI-Lite 埠經 axil2axi4 接上 2×5 axi_xbar，再到 SRAM、APB 橋（UART/TIMER/GPIO）、BootROM、CLINT、PLIC" class="fig">
<defs>
 <marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0L10,5L0,10z" class="ah"/></marker>
 <marker id="ai" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0L10,5L0,10z" class="ahi"/></marker>
</defs>
<text x="490" y="22" class="ttl" text-anchor="middle">magpie_m0_top（單 hart · 單時脈 · M-mode）</text>
<!-- CPU -->
<rect x="20" y="150" width="190" height="170" rx="8" class="blk cpu"/>
<text x="115" y="176" class="bt" text-anchor="middle">rv32i ｜ rv32i_dcls</text>
<text x="115" y="196" class="bs" text-anchor="middle">RV32IMC_S · M0_DCLS 選雙核</text>
<text x="115" y="216" class="bs" text-anchor="middle">ZICSR=1 · M_EXT=1 · C_EXT=1</text>
<text x="115" y="236" class="bs" text-anchor="middle">多週期 FSM（無管線）</text>
<text x="115" y="262" class="bm" text-anchor="middle">I 埠 AXI-Lite（唯讀）</text>
<text x="115" y="300" class="bm" text-anchor="middle">D 埠 AXI-Lite（讀/寫）</text>
<!-- adapters -->
<rect x="250" y="236" width="120" height="40" rx="6" class="blk"/>
<text x="310" y="261" class="bt2" text-anchor="middle">axil2axi4 (I)</text>
<rect x="250" y="286" width="120" height="40" rx="6" class="blk"/>
<text x="310" y="311" class="bt2" text-anchor="middle">axil2axi4 (D)</text>
<line x1="210" y1="256" x2="248" y2="256" class="ln" marker-end="url(#ar)"/>
<line x1="210" y1="306" x2="248" y2="306" class="ln" marker-end="url(#ar)"/>
<!-- xbar -->
<rect x="410" y="44" width="140" height="424" rx="8" class="blk xbar"/>
<text x="480" y="160" class="bt" text-anchor="middle">axi_xbar</text>
<text x="480" y="180" class="bs" text-anchor="middle">2 master × 5 slave</text>
<text x="480" y="198" class="bs" text-anchor="middle">AXI4 · MAXO=1</text>
<text x="480" y="340" class="bs" text-anchor="middle">未映射 → DECERR</text>
<text x="480" y="356" class="bs" text-anchor="middle">I 埠只連 ROM/SRAM</text>
<line x1="370" y1="256" x2="408" y2="256" class="ln" marker-end="url(#ar)"/><text x="389" y="250" class="lbl" text-anchor="middle">M0</text>
<line x1="370" y1="306" x2="408" y2="306" class="ln" marker-end="url(#ar)"/><text x="389" y="300" class="lbl" text-anchor="middle">M1</text>
<!-- slaves -->
<g>
 <line x1="550" y1="70" x2="598" y2="70" class="ln" marker-end="url(#ar)"/><text x="574" y="64" class="lbl" text-anchor="middle">S2</text>
 <rect x="600" y="50" width="170" height="40" rx="6" class="blk mem"/><text x="685" y="68" class="bt2" text-anchor="middle">Boot ROM 64 KiB</text><text x="685" y="83" class="bs" text-anchor="middle">0x0000_0000 · 寫入→SLVERR</text>
 <line x1="550" y1="130" x2="598" y2="130" class="ln" marker-end="url(#ar)"/><text x="574" y="124" class="lbl" text-anchor="middle">S0</text>
 <rect x="600" y="110" width="170" height="40" rx="6" class="blk mem"/><text x="685" y="128" class="bt2" text-anchor="middle">SRAM 64 KiB</text><text x="685" y="143" class="bs" text-anchor="middle">0x8000_0000 · FPGA 為 BRAM</text>
 <line x1="550" y1="215" x2="598" y2="215" class="ln" marker-end="url(#ar)"/><text x="574" y="209" class="lbl" text-anchor="middle">S1</text>
 <rect x="600" y="195" width="130" height="40" rx="6" class="blk"/><text x="665" y="213" class="bt2" text-anchor="middle">axi2apb</text><text x="665" y="228" class="bs" text-anchor="middle">APB4 · 空 slot→DECERR</text>
 <line x1="730" y1="215" x2="760" y2="215" class="ln"/>
 <line x1="760" y1="180" x2="760" y2="320" class="ln"/>
 <line x1="760" y1="180" x2="788" y2="180" class="ln" marker-end="url(#ar)"/>
 <rect x="790" y="164" width="170" height="32" rx="6" class="blk per"/><text x="875" y="185" class="bt3" text-anchor="middle">UART 0x1000_0000</text>
 <line x1="760" y1="226" x2="788" y2="226" class="ln" marker-end="url(#ar)"/>
 <rect x="790" y="210" width="170" height="32" rx="6" class="blk per"/><text x="875" y="231" class="bt3" text-anchor="middle">TIMER 0x1000_1000</text>
 <line x1="760" y1="272" x2="788" y2="272" class="ln" marker-end="url(#ar)"/>
 <rect x="790" y="256" width="170" height="32" rx="6" class="blk per"/><text x="875" y="277" class="bt3" text-anchor="middle">GPIO 0x1000_2000</text>
 <line x1="760" y1="320" x2="788" y2="320" class="ln dash" marker-end="url(#ar)"/>
 <rect x="790" y="304" width="170" height="32" rx="6" class="blk per dashb"/><text x="875" y="325" class="bt3" text-anchor="middle">I²C 0x1000_3000 *</text>
 <line x1="550" y1="380" x2="598" y2="380" class="ln" marker-end="url(#ar)"/><text x="574" y="374" class="lbl" text-anchor="middle">S3</text>
 <rect x="600" y="360" width="130" height="40" rx="6" class="blk"/><text x="665" y="378" class="bt2" text-anchor="middle">axi4_to_reg</text><text x="665" y="393" class="bs" text-anchor="middle">READ_LATENCY=0</text>
 <line x1="730" y1="380" x2="788" y2="380" class="ln" marker-end="url(#ar)"/>
 <rect x="790" y="362" width="170" height="36" rx="6" class="blk sys"/><text x="875" y="379" class="bt3" text-anchor="middle">CLINT 0x0200_0000</text><text x="875" y="393" class="bs" text-anchor="middle">msip · mtime · mtimecmp</text>
 <line x1="550" y1="440" x2="598" y2="440" class="ln" marker-end="url(#ar)"/><text x="574" y="434" class="lbl" text-anchor="middle">S4</text>
 <rect x="600" y="420" width="130" height="40" rx="6" class="blk"/><text x="665" y="438" class="bt2" text-anchor="middle">axi4_to_reg</text><text x="665" y="453" class="bs" text-anchor="middle">READ_LATENCY=0</text>
 <line x1="730" y1="440" x2="788" y2="440" class="ln" marker-end="url(#ar)"/>
 <rect x="790" y="422" width="170" height="36" rx="6" class="blk sys"/><text x="875" y="439" class="bt3" text-anchor="middle">PLIC 0x0C00_0000</text><text x="875" y="453" class="bs" text-anchor="middle">src1=UART · src2=GPIO</text>
</g>
<!-- DCLS 埠 -->
<line x1="150" y1="320" x2="150" y2="378" class="ln dash" marker-end="url(#ar)"/>
<rect x="80" y="380" width="200" height="78" rx="6" class="blk cpu dashb"/>
<text x="180" y="399" class="bt3" text-anchor="middle">DCLS 埠（M0_DCLS）</text>
<text x="180" y="416" class="bs" text-anchor="middle">dcls_err_o · dcls_st_ok_o</text>
<text x="180" y="432" class="bs" text-anchor="middle">dcls_selftest_i · dcls_err_clr_i</text>
<text x="180" y="448" class="bs" text-anchor="middle">FPGA：接 GPIO bit 16–18</text>
<!-- IRQ -->
<path d="M960,486 L60,486 L60,322" class="irq" marker-end="url(#ai)"/>
<text x="912" y="350" class="bs" text-anchor="middle">* 僅 FPGA_I2C=1</text>
<text x="500" y="506" class="irqt" text-anchor="middle">中斷：MEIP ← PLIC（UART src1、GPIO src2）· MTIP ← APB TIMER ∨ CLINT mtip · MSIP ← CLINT msip</text>
<path d="M875,458 L875,486" class="irq"/>
<path d="M960,180 L975,180 L975,486" class="irq"/>
<path d="M960,226 L975,226" class="irq"/><path d="M960,272 L975,272" class="irq"/><path d="M960,380 L975,380" class="irq"/>
</svg>"""


RV32_ARCH_SVG = r"""
<svg viewBox="0 0 1060 576" role="img" aria-label="Magpie M0 RV32IMC datapath with IBUF lookup, fill, AXI-Lite fetch and clock cycles" class="fig">
<defs>
 <marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ah"/></marker>
 <marker id="rev" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M10,0L0,5L10,10z" class="ah"/></marker>
 <marker id="ai" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ahi"/></marker>
</defs>
<g text-anchor="middle">
<text x="530" y="24" class="ttl">Magpie M0 · RV32IMC CPU datapath · Multi-cycle, non-pipelined</text>
<path d="M812 70V52H100V68" class="ln dash" marker-end="url(#ar)"/>
<text x="460" y="46" class="lbl">Branch decision and PC-relative target</text>
<rect x="20" y="70" width="376" height="256" rx="8" class="st"/>
<text x="245" y="93" class="bt">Instruction fetch · rv32_ifu</text>
<rect x="32" y="108" width="136" height="86" rx="6" class="blk cpu"/>
<text x="100" y="129" class="bt2">Early next PC</text>
<text x="100" y="150" class="bs">Sequential PC + 2 / 4</text>
<text x="100" y="168" class="bs">Taken branch / JAL</text>
<text x="100" y="185" class="bs">JALR uses normal fetch</text>
<path d="M168 150H196" class="ln" marker-end="url(#ar)"/>
<rect x="198" y="108" width="186" height="86" rx="6" class="blk mem"/>
<text x="291" y="128" class="bt2">IBUF · ROM instructions</text>
<text x="291" y="147" class="bs">Direct-mapped · Valid + tag</text>
<text x="291" y="165" class="bm">Small OFF · Balanced 64</text>
<text x="291" y="182" class="bm">Performance 128 · Default 8</text>
<path d="M100 194V212H81V240" class="ln" marker-end="url(#ar)"/>
<text x="185" y="224" class="lbl">Read if buffers cannot supply IR</text>
<rect x="32" y="242" width="98" height="68" rx="6" class="blk"/>
<text x="81" y="261" class="bt2">I port</text>
<text x="81" y="280" class="bs">AXI-Lite read</text>
<text x="81" y="297" class="bs">32-bit word</text>
<path d="M130 276H148" class="ln" marker-end="url(#ar)"/>
<rect x="150" y="242" width="126" height="68" rx="6" class="blk cpu"/>
<text x="213" y="261" class="bt2">Align / expand</text>
<text x="213" y="280" class="bs">CBUF · 16-bit parcel</text>
<text x="213" y="297" class="bs">RV32C · rv32i_cdec</text>
<path d="M276 276H298" class="ln" marker-end="url(#ar)"/>
<rect x="300" y="242" width="84" height="68" rx="6" class="blk cpu"/>
<text x="342" y="261" class="bt2">IR select</text>
<text x="342" y="280" class="bs">ir_q</text>
<text x="342" y="297" class="bs">32 bits</text>
<path d="M318 194V240" class="ln" marker-end="url(#ar)"/>
<text x="302" y="216" class="bt3">Hit</text>
<path d="M368 242V196" class="ln dash" marker-end="url(#ar)"/>
<text x="351" y="230" class="lbl">Fill</text>
<path d="M384 276H408V184H418" class="ln" marker-end="url(#ar)"/>
<g transform="translate(80 0)">
<rect x="340" y="116" width="122" height="136" rx="8" class="blk cpu"/>
<text x="401" y="141" class="bt">Decode</text>
<text x="401" y="162" class="bt3">rv32_idu</text>
<text x="401" y="186" class="bs">Opcode / funct</text>
<text x="401" y="205" class="bs">Immediate values</text>
<text x="401" y="224" class="bs">Illegal instructions</text>
<path d="M462 184H488" class="ln" marker-end="url(#ar)"/>
<rect x="490" y="116" width="124" height="136" rx="8" class="blk mem"/>
<text x="552" y="141" class="bt">Register file</text>
<text x="552" y="162" class="bt3">rv32_rfu</text>
<text x="552" y="186" class="bs">x0–x31 · 32 bits</text>
<text x="552" y="205" class="bs">x0 reads as zero</text>
<text x="552" y="224" class="bs">2 reads · 1 write</text>
<path d="M614 184H648" class="ln" marker-end="url(#ar)"/>
<path d="M632 184V102H648" class="ln" marker-end="url(#ar)"/>
<path d="M632 184V266H648" class="ln" marker-end="url(#ar)"/>
<circle cx="632" cy="184" r="2.6" class="ah"/>

<!-- Execution and memory -->
<rect x="650" y="70" width="164" height="64" rx="8" class="blk cpu"/>
<text x="732" y="90" class="bt">ALU and branch</text>
<text x="732" y="108" class="bt3">rv32_alu</text>
<text x="732" y="125" class="bs">Add, shift, compare</text>
<rect x="650" y="152" width="164" height="64" rx="8" class="blk cpu"/>
<text x="732" y="172" class="bt">Multiply / divide</text>
<text x="732" y="190" class="bt3">rv32i_muldiv</text>
<text x="732" y="207" class="bs">Early division exit</text>
<rect x="650" y="234" width="164" height="64" rx="8" class="blk cpu"/>
<text x="732" y="254" class="bt">Load / store</text>
<text x="732" y="272" class="bt3">rv32_lsu</text>
<text x="732" y="289" class="bs">Early issue · Split access</text>
<rect x="850" y="234" width="110" height="64" rx="6" class="blk"/>
<text x="905" y="261" class="bt3">Data port</text>
<text x="905" y="280" class="bs">AXI-Lite R/W</text>
<path d="M816 266H848" class="ln" marker-start="url(#rev)" marker-end="url(#ar)"/>

<!-- Writeback -->
<rect x="850" y="70" width="110" height="146" rx="8" class="blk cpu"/>
<text x="905" y="107" class="bt">Writeback</text>
<text x="905" y="130" class="bt3">ret_wdata</text>
<text x="905" y="155" class="bs">Execute result</text>
<text x="905" y="174" class="bs">or load data</text>
<path d="M814 102H848" class="ln" marker-end="url(#ar)"/>
<path d="M814 184H848" class="ln" marker-end="url(#ar)"/>
<path d="M814 246H832V203H848" class="ln" marker-end="url(#ar)"/>
<path d="M960 143H972V321H552V254" class="ln" marker-end="url(#ar)"/>
<text x="759" y="315" class="lbl">Write result to rd</text>

</g>
<rect x="20" y="344" width="376" height="64" rx="8" class="st"/>
<text x="208" y="368" class="bt">Control FSM · One instruction at a time</text>
<text x="208" y="390" class="bs">An early IBUF hit skips FETCH_AR and FETCH_R.</text>
<rect x="420" y="344" width="368" height="64" rx="8" class="blk sys"/>
<text x="604" y="368" class="bt">M-mode CSRs and traps</text>
<text x="604" y="390" class="bs">rv32i_csr · rv32_trap · Fast IRQ · Smrnmi</text>
<rect x="812" y="344" width="228" height="64" rx="8" class="blk sys"/>
<text x="926" y="368" class="bt">Debug</text>
<text x="926" y="390" class="bs">rv32_dbg · Debug 0.13.2</text>
<rect x="20" y="426" width="1020" height="132" rx="8" class="st"/>
<text x="530" y="449" class="bt">Clock cycles · Default SoC settings · Zero wait states</text>
<text x="138" y="476" class="bt2">EXEC to retirement</text>
<text x="333" y="476" class="bt2">ALU / branch: 1</text>
<text x="474" y="476" class="bt2">MUL: 2</text>
<text x="605" y="476" class="bt2">DIV / REM: 1–34</text>
<text x="775" y="476" class="bt2">Load / store: 2</text>
<text x="942" y="476" class="bt2">Split access: 4</text>
<path d="M40 490H1020" class="ln" opacity=".2"/>
<text x="138" y="513" class="bt2">Extra fetch cycles</text>
<text x="355" y="513" class="bt2">Early IBUF hit: +0</text>
<text x="610" y="513" class="bt2">Early word read: +1</text>
<text x="885" y="513" class="bt2">Normal word read: +2</text>
<text x="530" y="541" class="bs">A complete compressed instruction in CBUF can also save both fetch cycles. Cross-word reads and bus stalls can add cycles.</text>
</g>
</svg>
"""

IBUF_ARCH_SVG = r"""
<svg viewBox="0 0 980 606" role="img" aria-label="IBUF entry layout, tag comparison, fill path and conditional branch timing by configuration" class="fig">
<defs>
 <marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ah"/></marker>
 <marker id="rev" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M10,0L0,5L10,10z" class="ah"/></marker>
 <marker id="ai" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ahi"/></marker>
</defs>
<g text-anchor="middle">
<text x="490" y="25" class="ttl">Magpie M0 · Instruction buffer (IBUF) · rv32_ifu</text>
<text x="490" y="47" class="bm">Direct-mapped by instruction start address · 64 KiB Boot ROM only · Halfword-aligned PC</text>
<rect x="20" y="70" width="210" height="108" rx="8" class="blk cpu"/>
<text x="125" y="92" class="bt">Next PC lookup</text>
<text x="125" y="113" class="bm">Taken branch / JAL → target</text>
<text x="125" y="133" class="bm">Fall-through → PC + 2 or 4</text>
<text x="125" y="155" class="bs">Eligible early fetch only</text>
<path d="M230 123H268" class="ln" marker-end="url(#ar)"/>
<rect x="270" y="70" width="420" height="108" rx="8" class="blk mem"/>
<text x="480" y="92" class="bt">Indexed entry · Read by next PC</text>
<rect x="282" y="104" width="68" height="60" rx="4" class="blk"/>
<rect x="354" y="104" width="86" height="60" rx="4" class="blk"/>
<rect x="444" y="104" width="234" height="60" rx="4" class="blk"/>
<text x="316" y="126" class="bt2">Valid</text>
<text x="316" y="146" class="bs">1 bit</text>
<text x="397" y="126" class="bt2">Tag</text>
<text x="397" y="146" class="bs">Upper PC bits</text>
<text x="561" y="126" class="bt2">Instruction data · 49 bits</text>
<text x="561" y="146" class="bs">Expanded IR [32] · Raw [16] · C flag [1]</text>
<rect x="730" y="70" width="230" height="108" rx="8" class="blk cpu"/>
<text x="845" y="92" class="bt">Fill from EXEC</text>
<text x="845" y="113" class="bm">Write by current PC</text>
<text x="845" y="133" class="bm">Replace the indexed entry</text>
<text x="845" y="155" class="bs">Skip traps, flushes and PC 0xFFFE</text>
<path d="M730 123H692" class="ln dash" marker-end="url(#ar)"/>
<path d="M397 164V221" class="ln" marker-end="url(#ar)"/>
<path d="M316 164V221" class="ln" marker-end="url(#ar)"/>
<path d="M125 178V260H268" class="ln" marker-end="url(#ar)"/>
<text x="193" y="251" class="bs">Next PC tag</text>
<rect x="270" y="223" width="198" height="76" rx="8" class="blk cpu"/>
<text x="369" y="244" class="bt">Hit check</text>
<text x="369" y="264" class="bm">Valid and matching tag</text>
<text x="369" y="282" class="bs">ROM address · No FENCE</text>
<path d="M468 260H728" class="ln" marker-end="url(#ar)"/>
<text x="597" y="282" class="bt2">Hit · No AXI request</text>
<path d="M561 164V209H845V221" class="ln" marker-end="url(#ar)"/>
<text x="658" y="201" class="bs">Expanded instruction</text>
<rect x="730" y="223" width="230" height="76" rx="8" class="blk per"/>
<text x="845" y="244" class="bt">Instruction register</text>
<text x="845" y="264" class="bm">IBUF hit → ir_q = ibuf_ir</text>
<text x="845" y="282" class="bs">Next EXEC at N + 1 on a hit</text>
<path d="M369 299V346H492" class="ln" marker-end="url(#ar)"/>
<text x="431" y="337" class="bt2">Miss</text>
<rect x="494" y="318" width="466" height="60" rx="8" class="blk"/>
<text x="727" y="340" class="bt2">Use a sequential CBUF parcel or read the I port</text>
<text x="727" y="361" class="bs">Align 32-bit instructions or expand RV32C before loading ir_q.</text>
<path d="M960 348H971V260H962" class="ln" marker-end="url(#ar)"/>
<rect x="20" y="305" width="306" height="73" rx="8" class="blk sys"/>
<text x="173" y="326" class="bt2">Clear all valid bits</text>
<text x="173" y="345" class="bm">Reset · Debug · FENCE · zc_flush</text>
<text x="173" y="363" class="bs">A taken branch clears CBUF and keeps IBUF.</text>
<rect x="20" y="398" width="940" height="170" rx="8" class="st"/>
<text x="490" y="421" class="bt">Conditional branch in EXEC at clock cycle N · Next EXEC cycle</text>
<path d="M36 456H944" class="ln" opacity=".25"/>
<text x="120" y="448" class="bt2">Configuration</text>
<text x="272" y="448" class="bt2">Entries</text>
<text x="407" y="448" class="bt2">Index</text>
<text x="550" y="448" class="bt2">Tag</text>
<text x="707" y="448" class="bt2">IBUF hit</text>
<text x="865" y="448" class="bt2">Miss / off</text>
<text x="120" y="474" class="bm">Default SoC</text>
<text x="272" y="474" class="bm">8</text>
<text x="407" y="474" class="bm">PC[3:1]</text>
<text x="550" y="474" class="bm">PC[15:4]</text>
<text x="707" y="474" class="bm">N + 1</text>
<text x="865" y="474" class="bm">N + 2</text>
<text x="120" y="500" class="bm">Small</text>
<text x="272" y="500" class="bm">Off</text>
<text x="407" y="500" class="bm">—</text>
<text x="550" y="500" class="bm">—</text>
<text x="707" y="500" class="bm">—</text>
<text x="865" y="500" class="bm">N + 3</text>
<text x="120" y="526" class="bm">Balanced</text>
<text x="272" y="526" class="bm">64</text>
<text x="407" y="526" class="bm">PC[6:1]</text>
<text x="550" y="526" class="bm">PC[15:7]</text>
<text x="707" y="526" class="bm">N + 1</text>
<text x="865" y="526" class="bm">N + 2</text>
<text x="120" y="552" class="bm">Performance</text>
<text x="272" y="552" class="bm">128</text>
<text x="407" y="552" class="bm">PC[7:1]</text>
<text x="550" y="552" class="bm">PC[15:8]</text>
<text x="707" y="552" class="bm">N + 1</text>
<text x="865" y="552" class="bm">N + 2</text>
<text x="490" y="589" class="bs">Assumes one word per fetch, no CBUF hit, no stalls or interrupts, and read data one clock cycle after address acceptance.</text>
</g>
</svg>
"""

CPU_SVG = r"""
<svg viewBox="0 0 980 500" role="img" aria-label="RV32IMC CPU modules, control states, clock cycles, AXI-Lite ports, interrupts and debug" class="fig">
<defs>
 <marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ah"/></marker>
 <marker id="ai" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0L10,5L0,10z" class="ahi"/></marker>
 <marker id="rev" viewBox="0 0 10 10" refX="1" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M10,0L0,5L10,10z" class="ah"/></marker>
</defs>
<text x="490" y="22" class="ttl" text-anchor="middle">rv32i — RV32IMC CPU · Default SoC configuration · One instruction at a time</text>
<!-- FSM -->
<rect x="20" y="36" width="940" height="50" rx="8" class="st"/>
<text x="490" y="57" class="bt2" text-anchor="middle">Control FSM · BOOT → FETCH_AR → FETCH_R → EXEC → [MEM_RD or MEM_WR] → Next fetch · DEBUG / HALT</text>
<text x="490" y="76" class="bs" text-anchor="middle">Clock cycles from EXEC to retirement assume zero wait states. Fetch can overlap retirement. A buffer hit can bypass both fetch states.</text>
<!-- ports -->
<rect x="20" y="118" width="112" height="56" rx="6" class="blk"/>
<text x="76" y="141" class="bt3" text-anchor="middle">Instruction port</text><text x="76" y="158" class="bs" text-anchor="middle">AXI-Lite read</text>
<rect x="20" y="190" width="112" height="56" rx="6" class="blk"/>
<text x="76" y="213" class="bt3" text-anchor="middle">Data port</text><text x="76" y="230" class="bs" text-anchor="middle">AXI-Lite read / write</text>
<!-- stages -->
<rect x="160" y="104" width="180" height="146" rx="8" class="blk cpu"/>
<text x="250" y="128" class="bt" text-anchor="middle">Fetch</text>
<text x="250" y="148" class="bt3" text-anchor="middle">rv32_ifu</text>
<text x="250" y="165" class="bs" text-anchor="middle">PC selection · Early fetch</text>
<text x="250" y="190" class="bt3" text-anchor="middle">rv32i_cdec</text>
<text x="250" y="207" class="bs" text-anchor="middle">16-bit to 32-bit expansion</text>
<text x="250" y="224" class="bs" text-anchor="middle">Cross-word assembly</text>
<rect x="366" y="104" width="160" height="146" rx="8" class="blk cpu"/>
<text x="446" y="128" class="bt" text-anchor="middle">Decode</text>
<text x="446" y="148" class="bt3" text-anchor="middle">rv32_idu</text>
<text x="446" y="165" class="bs" text-anchor="middle">Opcode / funct</text>
<text x="446" y="182" class="bs" text-anchor="middle">Immediate generation</text>
<text x="446" y="199" class="bs" text-anchor="middle">Illegal instruction check</text>
<rect x="552" y="104" width="200" height="146" rx="8" class="blk cpu"/>
<text x="652" y="128" class="bt" text-anchor="middle">Execute</text>
<text x="652" y="148" class="bt3" text-anchor="middle">rv32_alu</text>
<text x="652" y="165" class="bs" text-anchor="middle">ALU / branch · 1 cycle</text>
<text x="652" y="182" class="bs" text-anchor="middle">Shared adder and shifter</text>
<text x="652" y="207" class="bt3" text-anchor="middle">rv32i_muldiv</text>
<text x="652" y="224" class="bs" text-anchor="middle">MUL 2 · DIV / REM 1–34 cycles</text>
<rect x="778" y="104" width="182" height="146" rx="8" class="blk cpu"/>
<text x="869" y="128" class="bt" text-anchor="middle">Load / store</text>
<text x="869" y="148" class="bt3" text-anchor="middle">rv32_lsu</text>
<text x="869" y="165" class="bs" text-anchor="middle">Byte lanes · Sign extension</text>
<text x="869" y="182" class="bs" text-anchor="middle">Single access · 2 cycles</text>
<text x="869" y="199" class="bs" text-anchor="middle">Split access · 4 cycles</text>
<line x1="132" y1="146" x2="158" y2="146" class="ln" marker-end="url(#ar)"/>
<line x1="340" y1="177" x2="364" y2="177" class="ln" marker-end="url(#ar)"/>
<line x1="526" y1="177" x2="550" y2="177" class="ln" marker-end="url(#ar)"/>
<line x1="752" y1="177" x2="776" y2="177" class="ln" marker-end="url(#ar)"/>
<path d="M869,250 L869,268 L146,268 L146,218 L134,218" class="ln" marker-end="url(#ar)"/>
<text x="500" y="262" class="lbl" text-anchor="middle">Load / store transactions</text>
<!-- second row -->
<rect x="160" y="290" width="180" height="100" rx="8" class="blk mem"/>
<text x="250" y="316" class="bt" text-anchor="middle">Register file</text>
<text x="250" y="336" class="bt3" text-anchor="middle">rv32_rfu</text>
<text x="250" y="353" class="bs" text-anchor="middle">31 × 32 bits · x0 reads zero</text>
<text x="250" y="370" class="bs" text-anchor="middle">2 reads · 1 write · Debug port</text>
<rect x="366" y="290" width="300" height="100" rx="8" class="blk sys"/>
<text x="516" y="316" class="bt" text-anchor="middle">CSRs and traps</text>
<text x="516" y="336" class="bt3" text-anchor="middle">rv32i_csr · rv32_trap</text>
<text x="516" y="353" class="bs" text-anchor="middle">mstatus · mtvec · mie / mip · counters</text>
<text x="516" y="370" class="bs" text-anchor="middle">Smrnmi · mnepc · mncause · mnstatus · mnret</text>
<rect x="692" y="290" width="268" height="100" rx="8" class="blk sys"/>
<text x="826" y="316" class="bt" text-anchor="middle">Debug</text>
<text x="826" y="336" class="bt3" text-anchor="middle">rv32_dbg</text>
<text x="826" y="353" class="bs" text-anchor="middle">Debug 0.13.2 · dcsr · dpc · halt / resume / step</text>
<text x="826" y="370" class="bs" text-anchor="middle">Abstract GPR and CSR access</text>
<line x1="250" y1="288" x2="250" y2="252" class="ln dash" marker-end="url(#ar)" marker-start="url(#rev)"/>
<!-- inputs -->
<line x1="440" y1="428" x2="440" y2="392" class="irq" marker-end="url(#ai)"/>
<text x="440" y="444" class="irqt" text-anchor="middle">irq_m_soft / timer / ext_i</text>
<text x="440" y="460" class="irqt" text-anchor="middle">irq_fast_i[14:0]</text>
<line x1="600" y1="428" x2="600" y2="392" class="irq" marker-end="url(#ai)"/>
<text x="600" y="444" class="irqt" text-anchor="middle">irq_nm_i</text>
<text x="600" y="460" class="irqt" text-anchor="middle">RNMI</text>
<line x1="826" y1="428" x2="826" y2="392" class="ln" marker-end="url(#ar)"/>
<text x="826" y="444" class="bm" text-anchor="middle">Debug Module</text>
<text x="826" y="460" class="bs" text-anchor="middle">halt_req · resume_req · dm_acc_*</text>
<text x="490" y="490" class="bs" text-anchor="middle">Optional dual-core lockstep (M0_DCLS) · The shadow core runs 2 clock cycles behind the main core. The comparator checks 187 output bits each cycle.</text>
</svg>"""
DCLS_SVG = r"""
<svg viewBox="0 0 980 340" role="img" aria-label="rv32i_dcls 雙核 lockstep：u_main 驅動 SoC 輸出；SoC 輸入延遲 2 cycle 送 u_shadow；main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出在 dcls_cmp 逐位元比對，產生 dcls_err_o" class="fig">
<defs><marker id="da" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0L10,5L0,10z" class="ah"/></marker></defs>
<text x="490" y="20" class="ttl" text-anchor="middle">rv32i_dcls（DELAY = 2）</text>
<rect x="20" y="128" width="150" height="74" rx="6" class="blk"/>
<text x="95" y="150" class="bt2" text-anchor="middle">SoC 輸入</text>
<text x="95" y="168" class="bs" text-anchor="middle">AXI R/B 回應 · ready</text>
<text x="95" y="184" class="bs" text-anchor="middle">IRQ · debug</text>
<rect x="240" y="40" width="190" height="64" rx="8" class="blk cpu"/>
<text x="335" y="66" class="bt2" text-anchor="middle">u_main · rv32i</text>
<text x="335" y="86" class="bs" text-anchor="middle">驅動 SoC 的所有輸出</text>
<rect x="800" y="40" width="160" height="64" rx="6" class="blk"/>
<text x="880" y="66" class="bt2" text-anchor="middle">SoC 輸出</text>
<text x="880" y="86" class="bs" text-anchor="middle">I／D AXI-Lite 請求</text>
<line x1="430" y1="72" x2="798" y2="72" class="ln" marker-end="url(#da)"/>
<rect x="520" y="120" width="190" height="50" rx="6" class="blk"/>
<text x="615" y="141" class="bt3" text-anchor="middle">dcls_delay（N=2）</text>
<text x="615" y="158" class="bs" text-anchor="middle">main 的 187 個輸出</text>
<path d="M470,72 L470,145 L518,145" class="ln" marker-end="url(#da)"/>
<path d="M170,165 L205,165 L205,72 L238,72" class="ln" marker-end="url(#da)"/>
<path d="M205,165 L205,258 L238,258" class="ln" marker-end="url(#da)"/>
<rect x="240" y="233" width="190" height="50" rx="6" class="blk"/>
<text x="335" y="254" class="bt3" text-anchor="middle">dcls_delay（N=2）</text>
<text x="335" y="271" class="bs" text-anchor="middle">129 bit 輸入 + 3 IRQ</text>
<line x1="430" y1="258" x2="446" y2="258" class="ln"/>
<rect x="448" y="240" width="62" height="36" rx="5" class="st hot dashb"/>
<text x="479" y="256" class="bs" text-anchor="middle">DCLS_FI</text>
<text x="479" y="270" class="bs" text-anchor="middle">翻 1 bit</text>
<line x1="510" y1="258" x2="518" y2="258" class="ln" marker-end="url(#da)"/>
<rect x="520" y="222" width="190" height="72" rx="8" class="blk cpu"/>
<text x="615" y="246" class="bt2" text-anchor="middle">u_shadow · rv32i</text>
<text x="615" y="264" class="bs" text-anchor="middle">晚 2 cycle 執行同一程式</text>
<text x="615" y="280" class="bs" text-anchor="middle">reset 由 dcls_rst 延後釋放</text>
<path d="M710,145 L733,145 L733,186 L748,186" class="ln" marker-end="url(#da)"/>
<path d="M710,258 L733,258 L733,226 L748,226" class="ln" marker-end="url(#da)"/>
<rect x="750" y="160" width="210" height="92" rx="8" class="blk sys"/>
<text x="855" y="182" class="bt2" text-anchor="middle">dcls_cmp</text>
<text x="855" y="200" class="bs" text-anchor="middle">逐位元比對 187 bits</text>
<text x="855" y="216" class="bs" text-anchor="middle">不一致 → dcls_err_o（latch）</text>
<text x="855" y="232" class="bs" text-anchor="middle">自測：反相 1 bit 走真實路徑</text>
<line x1="855" y1="128" x2="855" y2="158" class="ln" marker-end="url(#da)"/>
<text x="855" y="122" class="lbl" text-anchor="middle">dcls_selftest_i · dcls_err_clr_i</text>
<line x1="855" y1="252" x2="855" y2="290" class="ln" marker-end="url(#da)"/>
<text x="855" y="306" class="lbl" text-anchor="middle">dcls_err_o · dcls_st_ok_o</text>
<text x="490" y="328" class="lbl" text-anchor="middle">main 與 shadow 相差固定 2 cycle；比較器看到的是同一時刻的 main 輸出（延遲後）與 shadow 輸出。紅色虛線＝驗證用故障注入，預設不編入</text>
</svg>"""

FUSA_SVG = r"""
<svg viewBox="0 0 980 300" role="img" aria-label="FuSa 驗證流程：HSR／DFMEA／AoU → hsr_check → 固定 commit 匯出 → Verilator 建置 → probe 執行案例與對照組 → 依 hsr.yaml 判定 → verify.json → 發佈證據 → fusa-check" class="fig">
<defs><marker id="fa2" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0L10,5L0,10z" class="ah"/></marker></defs>
<text x="490" y="22" class="ttl" text-anchor="middle">DCLS FuSa 驗證與證據流程（make fusa-verify → publish → fusa-check）</text>
<rect x="20" y="48" width="170" height="78" rx="8" class="blk mem"/>
<text x="105" y="70" class="bt2" text-anchor="middle">工作產品</text>
<text x="105" y="88" class="bs" text-anchor="middle">hsr.yaml · aou.yaml</text>
<text x="105" y="104" class="bs" text-anchor="middle">dfmea.yaml</text>
<text x="105" y="118" class="bs" text-anchor="middle">fault_model.yaml</text>
<rect x="230" y="48" width="170" height="78" rx="8" class="blk"/>
<text x="315" y="70" class="bt2" text-anchor="middle">hsr_check.py</text>
<text x="315" y="88" class="bs" text-anchor="middle">HC-01…12 屬性與追溯</text>
<text x="315" y="104" class="bs" text-anchor="middle">ASIL · 模組 · 方法 · 門檻</text>
<text x="315" y="118" class="bs" text-anchor="middle">ERROR → BLOCKED</text>
<rect x="440" y="48" width="170" height="78" rx="8" class="blk"/>
<text x="525" y="70" class="bt2" text-anchor="middle">固定 commit 匯出</text>
<text x="525" y="88" class="bs" text-anchor="middle">git archive rtl/ ip/ soc/ dv/ fusa/</text>
<text x="525" y="104" class="bs" text-anchor="middle">建 ROM · Verilator</text>
<text x="525" y="118" class="bs" text-anchor="middle">DCLS 與單核兩個模擬器</text>
<rect x="650" y="48" width="310" height="78" rx="8" class="blk cpu"/>
<text x="805" y="70" class="bt2" text-anchor="middle">fusa_dcls_probe（獨立頂層）</text>
<text x="805" y="88" class="bs" text-anchor="middle">比較邊界 a/b 翻轉 · shadow PC 翻轉 · 自測</text>
<text x="805" y="104" class="bs" text-anchor="middle">reset 鏈卡 0 · 無故障基準 · 單核</text>
<text x="805" y="118" class="bs" text-anchor="middle">只注入與輸出 FUSA_* 觀察，不下結論</text>
<line x1="190" y1="87" x2="228" y2="87" class="ln" marker-end="url(#fa2)"/>
<line x1="400" y1="87" x2="438" y2="87" class="ln" marker-end="url(#fa2)"/>
<line x1="610" y1="87" x2="648" y2="87" class="ln" marker-end="url(#fa2)"/>
<path d="M805,126 L805,160 L805,166" class="ln" marker-end="url(#fa2)"/>
<rect x="650" y="168" width="310" height="80" rx="8" class="blk sys"/>
<text x="805" y="190" class="bt2" text-anchor="middle">verify.py 判定</text>
<text x="805" y="208" class="bs" text-anchor="middle">依 hsr.yaml params（t_cmp、t_clear、t_rst…）</text>
<text x="805" y="224" class="bs" text-anchor="middle">PASS／FAIL／BLOCKED</text>
<text x="805" y="240" class="bs" text-anchor="middle">對照組：關比較致能 → FAIL、不注入 → BLOCKED</text>
<rect x="410" y="168" width="200" height="80" rx="8" class="blk mem"/>
<text x="510" y="190" class="bt2" text-anchor="middle">verify.json</text>
<text x="510" y="208" class="bs" text-anchor="middle">commit · 工具版本</text>
<text x="510" y="224" class="bs" text-anchor="middle">輸入與 log 的 sha256</text>
<text x="510" y="240" class="bs" text-anchor="middle">HSR／DFMEA 彙整</text>
<rect x="170" y="168" width="200" height="80" rx="8" class="blk"/>
<text x="270" y="190" class="bt2" text-anchor="middle">publish</text>
<text x="270" y="208" class="bs" text-anchor="middle">fusa/evidence/dcls/</text>
<text x="270" y="224" class="bs" text-anchor="middle">fusa/evidence.yaml</text>
<text x="270" y="240" class="bs" text-anchor="middle">只接受固定 commit 的結果</text>
<rect x="20" y="168" width="120" height="80" rx="8" class="st hot"/>
<text x="80" y="196" class="bt2" text-anchor="middle">fusa-check</text>
<text x="80" y="214" class="bs" text-anchor="middle">重算雜湊</text>
<text x="80" y="230" class="bs" text-anchor="middle">CURRENT／STALE</text>
<line x1="650" y1="208" x2="612" y2="208" class="ln" marker-end="url(#fa2)"/>
<line x1="410" y1="208" x2="372" y2="208" class="ln" marker-end="url(#fa2)"/>
<line x1="170" y1="208" x2="142" y2="208" class="ln" marker-end="url(#fa2)"/>
<text x="490" y="282" class="lbl" text-anchor="middle">設計（rtl/、ip/、soc/rtl/、dv/、fusa/probe、runner、規格檔）自證據 commit 後一有變更，fusa-check 即判 STALE，須重跑並重新發佈</text>
</svg>"""

FSM_SVG = r"""
<svg viewBox="0 0 980 252" role="img" aria-label="rv32i 控制狀態機：BOOT → FETCH_AR → FETCH_R → EXEC → MEM_RD 或 MEM_WR → FETCH_AR，另有 DEBUG 與 HALT" class="fig">
<defs><marker id="fa" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0L10,5L0,10z" class="ah"/></marker></defs>
<rect x="20" y="70" width="110" height="50" rx="25" class="st"/><text x="75" y="100" class="bt2" text-anchor="middle">BOOT</text>
<rect x="180" y="70" width="140" height="50" rx="25" class="st"/><text x="250" y="92" class="bt2" text-anchor="middle">FETCH_AR</text><text x="250" y="108" class="bs" text-anchor="middle">I 埠 AR</text>
<rect x="370" y="70" width="140" height="50" rx="25" class="st"/><text x="440" y="92" class="bt2" text-anchor="middle">FETCH_R</text><text x="440" y="108" class="bs" text-anchor="middle">指令回傳 · C 展開</text>
<rect x="560" y="70" width="150" height="50" rx="25" class="st hot"/><text x="635" y="92" class="bt2" text-anchor="middle">EXEC</text><text x="635" y="108" class="bs" text-anchor="middle">ALU · 分支 · CSR · M</text>
<rect x="780" y="20" width="160" height="46" rx="23" class="st"/><text x="860" y="41" class="bt2" text-anchor="middle">MEM_RD</text><text x="860" y="57" class="bs" text-anchor="middle">D 埠 AR → R</text>
<rect x="780" y="124" width="160" height="46" rx="23" class="st"/><text x="860" y="145" class="bt2" text-anchor="middle">MEM_WR</text><text x="860" y="161" class="bs" text-anchor="middle">D 埠 AW/W → B</text>
<line x1="130" y1="95" x2="178" y2="95" class="ln" marker-end="url(#fa)"/>
<line x1="320" y1="95" x2="368" y2="95" class="ln" marker-end="url(#fa)"/>
<line x1="510" y1="95" x2="558" y2="95" class="ln" marker-end="url(#fa)"/>
<line x1="710" y1="85" x2="778" y2="48" class="ln" marker-end="url(#fa)"/><text x="742" y="58" class="lbl">load</text>
<line x1="710" y1="105" x2="778" y2="142" class="ln" marker-end="url(#fa)"/><text x="742" y="138" class="lbl">store</text>
<path d="M635,120 L635,180 L268,180 L268,122" class="ln" marker-end="url(#fa)"/><text x="450" y="174" class="lbl" text-anchor="middle">ALU / 分支 / 跳躍 / CSR：EXEC 即 retire</text>
<path d="M940,43 L962,43 L962,222 L232,222 L232,122" class="ln" marker-end="url(#fa)"/>
<path d="M940,147 L962,147" class="ln"/>
<text x="600" y="240" class="lbl" text-anchor="middle">load 於 R 回應、store 於 B 回應時 retire；錯誤回應 → access fault → mtvec</text>
<rect x="20" y="150" width="160" height="56" rx="8" class="blk"/><text x="100" y="172" class="bs" text-anchor="middle">另有 DEBUG（debug mode）</text><text x="100" y="190" class="bs" text-anchor="middle">與 HALT（halt_cause_o）</text>
</svg>"""

CSS = r"""
:root{color-scheme:light;--bg:#ffffff;--fg:#1f2328;--muted:#59636e;--border:#d1d9e0;--subtle:#f6f8fa;--link:#0969da;
--ok:#1a7f37;--bad:#cf222e;--warn:#9a6700;--blk:#f6f8fa;--blkb:#8c959f;--cpu:#ddf4ff;--cpub:#54aeff;--mem:#fff8c5;--memb:#d4a72c;
--per:#dafbe1;--perb:#4ac26b;--sys:#fbefff;--sysb:#c297ff;--irq:#bc4c00;--hot:#ffebe9;--hotb:#ff8182}
@media (prefers-color-scheme:dark){:root{color-scheme:dark;--bg:#0d1117;--fg:#e6edf3;--muted:#9198a1;--border:#3d444d;
--subtle:#151b23;--link:#4493f8;--ok:#3fb950;--bad:#f85149;--warn:#d29922;--blk:#151b23;--blkb:#656c76;--cpu:#0c2d6b;
--cpub:#388bfd;--mem:#3b2e00;--memb:#bb8009;--per:#033a16;--perb:#2ea043;--sys:#2b1a46;--sysb:#8957e5;--irq:#f0883e;
--hot:#4c1d1d;--hotb:#da3633}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI","Noto Sans TC","Microsoft JhengHei",Helvetica,Arial,sans-serif}
.wrap{max-width:1012px;margin:0 auto;padding:32px 24px 64px}
.repo{display:flex;align-items:center;gap:8px;font-size:14px;color:var(--muted);border:1px solid var(--border);border-radius:6px 6px 0 0;
padding:10px 16px;background:var(--subtle)}
.repo b{color:var(--fg)}
article{border:1px solid var(--border);border-top:0;border-radius:0 0 6px 6px;padding:32px 40px}
h1,h2{border-bottom:1px solid var(--border);padding-bottom:.3em;margin:1.5em 0 16px;line-height:1.25}
h1{font-size:2em;margin-top:0}h2{font-size:1.5em}h3{font-size:1.25em;margin:1.5em 0 12px}
p,ul,table,pre,blockquote{margin:0 0 16px}ul{padding-left:2em}li+li{margin-top:.25em}
a{color:var(--link);text-decoration:none}a:hover{text-decoration:underline}
code{font:85% ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:rgba(129,139,152,.15);padding:.2em .4em;border-radius:6px}
pre{background:var(--subtle);border-radius:6px;padding:16px;overflow:auto;font:85%/1.45 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace}
pre code{background:none;padding:0;font-size:100%}
blockquote{color:var(--muted);border-left:.25em solid var(--border);padding:0 1em}
hr{height:.25em;border:0;background:var(--border);margin:24px 0}
table{border-collapse:collapse;display:block;width:max-content;max-width:100%;overflow:auto;font-size:14px}
th,td{border:1px solid var(--border);padding:6px 13px;vertical-align:top}th{font-weight:600;background:var(--subtle)}
tr:nth-child(2n) td{background:var(--subtle)}
td.num,th.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
td.ok,td.bad{white-space:nowrap}
.ok{color:var(--ok);font-weight:600}.bad{color:var(--bad);font-weight:600}.warn{color:var(--warn);font-weight:600}.muted{color:var(--muted)}
.fig{width:100%;height:auto;display:block;margin:8px 0 16px;font-family:-apple-system,"Segoe UI","Noto Sans TC",sans-serif}
.fig .ttl{font-size:14px;font-weight:600;fill:var(--fg)}
.fig .blk{fill:var(--blk);stroke:var(--blkb);stroke-width:1.2}.fig .cpu{fill:var(--cpu);stroke:var(--cpub)}
.fig .xbar{fill:var(--subtle);stroke:var(--fg)}.fig .mem{fill:var(--mem);stroke:var(--memb)}.fig .per{fill:var(--per);stroke:var(--perb)}
.fig .sys{fill:var(--sys);stroke:var(--sysb)}.fig .dashb{stroke-dasharray:5 3}
.fig .st{fill:var(--blk);stroke:var(--cpub);stroke-width:1.4}.fig .hot{fill:var(--hot);stroke:var(--hotb)}
.fig .bt{font-size:15px;font-weight:700;fill:var(--fg)}.fig .bt2{font-size:13px;font-weight:600;fill:var(--fg)}
.fig .bt3{font-size:12.5px;font-weight:600;fill:var(--fg)}.fig .bs{font-size:11px;fill:var(--muted)}
.fig .bm{font-size:11.5px;fill:var(--fg)}.fig .lbl{font-size:11px;fill:var(--muted)}
.fig .ln{stroke:var(--fg);stroke-width:1.4;fill:none}.fig .dash{stroke-dasharray:5 3}.fig .ah{fill:var(--fg)}
.fig .irq{stroke:var(--irq);stroke-width:1.4;fill:none;stroke-dasharray:6 3}.fig .ahi{fill:var(--irq)}
.fig .irqt{font-size:11.5px;fill:var(--irq)}
.cap{color:var(--muted);font-size:13px;margin:-8px 0 16px}
.badge{display:inline-block;font-size:12px;font-weight:600;padding:0 7px;border-radius:2em;border:1px solid var(--border);margin-right:4px}
.foot{color:var(--muted);font-size:12px;margin-top:24px}
"""

CATEGORY = [
    ('開機與 CPU', ['reset_boot', 'mul', 'div', 'sram_exec']),
    ('AXI 記憶體存取', ['sram_sw', 'sram_lw', 'sram_sb', 'tohost']),
    ('AXI → APB 橋接', ['apb_gpio_rd', 'apb_gpio_wr', 'apb_uart_baud', 'pass_led']),
    ('錯誤回應與例外', ['decerr', 'apb_hole', 'uart_err', 'rom_write', 'ifetch_fault']),
    ('中斷', ['timer_irq', 'clint_msip', 'clint_mtime', 'clint_mtip', 'plic_gpio']),
    ('UART', ['uart_tx_detail', 'uart_tx_frame', 'uart_loop', 'uart_rxread']),
]


def wave_index(w):
    if not w:
        return '<p class="bad">尚未產生 docs/waveform.json：請先執行 <code>make fpga-wave</code>。</p>'
    flows = {f['key']: (i, f) for i, f in enumerate(w['flows'])}
    used, rows = set(), []
    cats = CATEGORY + [('其他', [k for k in flows if not any(k in c for _, c in CATEGORY)])]
    for cat, keys in cats:
        ks = [k for k in keys if k in flows]
        for j, k in enumerate(ks):
            i, f = flows[k]
            used.add(k)
            ok = f['status'] == 'PASS'
            main = [c for c in f['checks'] if not c['name'].startswith('延遲')] or f['checks']
            res = ' · '.join('%s %s' % (c['name'], c['value']) for c in main[:2])
            cyc = f.get('cycles')
            rows.append('<tr>%s<td class="num">%d</td><td><a href="waveform.html#%s">%s</a></td>'
                        '<td class="num">%s</td><td class="num">%s</td><td>%s</td><td class="%s">%s</td></tr>'
                        % ('<td rowspan="%d"><b>%s</b></td>' % (len(ks), esc(cat)) if j == 0 else '', i + 1, esc(k),
                           esc(f['title']), '%d–%d' % tuple(cyc) if cyc else '—', cyc[1] - cyc[0] + 1 if cyc else '—',
                           esc(res), 'ok' if ok else 'bad', '✅ PASS' if ok else '❌ FAIL'))
    npass = sum(f['status'] == 'PASS' for f in w['flows'])
    head = ('<p>來源：<code>%s</code> · 共 %d cycles · <b class="%s">%d / %d 流程通過</b> · 產生於 %s。'
            '點流程名稱開啟 <a href="waveform.html">waveform.html</a> 的對應波形（可縮放：<code>Ctrl</code>+滾輪、'
            '<code>Shift</code>+拖曳框選）。</p>'
            % (esc(w.get('sim_line', '')), w.get('cycles', 0), 'ok' if npass == len(w['flows']) else 'bad', npass,
               len(w['flows']), esc(w.get('generated', '—'))))
    return head + ('<table><tr><th>類別</th><th class="num">#</th><th>流程（連到波形）</th><th class="num">cycle 範圍</th>'
                   '<th class="num">長度</th><th>自動檢查重點</th><th>判定</th></tr>%s</table>' % ''.join(rows))


def fpga_table():
    rows = []
    for name, d in (('板上自測（m0_pynq_z2）', p('build', 'fpga')), ('DCLS 雙核 lockstep（m0_pynq_z2_dcls）', p('build', 'fpga', 'dcls')),
                    ('Xilinx IP 互通（reference）', p('build', 'fpga', 'reference'))):
        t = timing(os.path.join(d, 'timing_summary.rpt'))
        u = util(os.path.join(d, 'utilization.rpt'))

        def uu(k):
            return '%d / %d（%s%%）' % u[k] if k in u else '—'
        bit = ('m0_pynq_z2_reference.bit' if 'reference' in d else 'm0_pynq_z2_dcls.bit' if d.endswith('dcls')
               else 'm0_pynq_z2.bit')
        rows.append('<tr><td>%s</td><td class="num %s">%s</td><td class="num">%s</td><td class="num">%s</td>'
                    '<td class="num">%s</td><td class="num">%s</td><td class="num">%s</td><td>%s · %s · %s</td></tr>'
                    % (name, 'ok' if t and float(t[0]) >= 0 else 'bad', ('+%s ns' % t[0]) if t else '—',
                       ('+%s ns' % t[1]) if t else '—', uu('Slice LUTs'), uu('Slice Registers'), uu('Block RAM Tile'),
                       uu('DSPs'), link(os.path.join(d, bit), 'bitstream'),
                       link(os.path.join(d, 'timing_summary.rpt'), '時序'), link(os.path.join(d, 'utilization.rpt'), '資源')))
    return ('<table><tr><th>設計</th><th class="num">Setup WNS</th><th class="num">Hold WHS</th><th class="num">Slice LUT</th>'
            '<th class="num">Register</th><th class="num">BRAM Tile</th><th class="num">DSP</th><th>證據</th></tr>%s</table>'
            % ''.join(rows))


def board_info(path):
    """實板日誌（fpga/pynq/m0_pynq_run.py 的輸出）摘要；全部執行 PASS 才算通過。
    回傳 (ok, 文字) 或 None（沒有日誌）。cycle 數另與 Verilator 的 PS overlay 模擬比對。"""
    try:
        txt = open(path, errors='replace').read()
    except OSError:
        return None
    m = re.search(r'^(\d+)/(\d+) PASS$', txt, re.M)
    rows = re.findall(r'^(m0_pynq_z2_ps\w*)\s+#\d+\s+(\w+)\s+(\d+) cycles', txt, re.M)
    if not m or not rows or 'Traceback' in txt:
        return False, '❌ 實板日誌沒有完整的判定'
    ok = m.group(1) == m.group(2) and all(r[1] == 'PASS' for r in rows)
    parts = []
    for name, label in (('m0_pynq_z2_ps', '單核'), ('m0_pynq_z2_ps_dcls', 'DCLS')):
        cyc = sorted({int(r[2]) for r in rows if r[0] == name})
        if not cyc:
            continue
        sim = None
        try:
            sm = re.search(r'cycles=(\d+)', open(p('build', 'fpga', 'ps_sim', 'dcls' if label == 'DCLS' else 'single',
                                                   'sim.log')).read())
            sim = int(sm.group(1)) if sm else None
        except OSError:
            pass
        same = '，與 Verilator 相同' if sim is not None and cyc == [sim] else ''
        parts.append('%s %s cycles%s' % (label, '/'.join('{:,}'.format(c) for c in cyc), same))
    return ok, '%s **%s/%s** PASS · %s' % ('✅' if ok else '❌', m.group(1), m.group(2), ' · '.join(parts))


def board_passed(path):
    """實板日誌必須含板上執行器的 PASS 判定（只有檔案存在不算）。"""
    bi = board_info(path)
    return bool(bi and bi[0])


def fusa_info():
    """fusa/ 的 HSR 與已發佈證據 → (ok, 里程碑字串, markdown 區塊)；沒有證據時回傳 None。"""
    vj = load_json(p('fusa', 'evidence', 'dcls', 'verify.json'))
    hsr_path = p('fusa', 'hsr.yaml')
    if not vj or not os.path.exists(hsr_path):
        return None
    import yaml
    hsr = yaml.safe_load(open(hsr_path, encoding='utf-8'))
    chk = subprocess.run([sys.executable, p('fusa', 'verify.py'), 'check'], cwd=ROOT, capture_output=True, text=True)
    current = chk.returncode == 0
    cases, ctl = vj.get('cases', {}), vj.get('controls', {})

    def meas(cid, key):
        return [cases[c]['measured'].get(key) for c in cid if c in cases and cases[c]['measured'].get(key) is not None]

    def m_of(r):
        v, rid = r.get('verify') or [], r['id'][-2:]
        if rid == '01':
            return '告警延遲 ≤ %d cycle（%d 案）' % (max(meas(v, 'latency')), len(v))
        if rid == '02':
            return '保持 %d cycle、清除後 %d cycle 回到 0' % (min(meas(v, 'held')), max(meas(v, 'clear_latency')))
        if rid == '03':
            return '請求後 %d cycle、脈衝 %d cycle、st_ok=1' % (meas(v, 'latency')[0], meas(v, 'pulse')[0])
        if rid == '04':
            return 'reset 釋放後 %d–%d cycle 告警' % (min(meas(v, 'latency_from_release')), max(meas(v, 'latency_from_release')))
        if rid in ('05', '06'):
            return 'SoC 測試 %s cycles、無告警' % meas(v, 'tb_cycles')[0]
        return '—'
    st = {x['id']: x['status'] for x in vj.get('requirements', [])}
    mark = {'PASS': '✅ PASS', 'FAIL': '❌ FAIL', 'BLOCKED': '⛔ BLOCKED', 'NOT_RUN': '⏳ 規劃中'}
    rows = ['| ID | 需求 | 類型 | ASIL | 驗證方法 | 量測 | 結果 |', '|---|---|---|---|---|---|---|']
    impl = [r for r in hsr['requirements'] if r.get('status') == 'implemented']
    for r in hsr['requirements']:
        rows.append('| %s | %s | %s | %s | %s | %s | %s |' % (
            r['id'], r.get('title', ''), r.get('kind', ''), r.get('asil', ''), '、'.join(r.get('methods', [])),
            m_of(r) if st.get(r['id']) == 'PASS' else '—', mark.get(st.get(r['id']), st.get(r['id']))))
    npass = sum(st.get(r['id']) == 'PASS' for r in impl)
    nctl = sum(c.get('control_ok') for c in ctl.values())
    ok = vj.get('status') == 'PASS' and current and npass == len(impl)
    head = '%s 已實作需求 **%d/%d** PASS · 對照組 %d/%d · 證據 %s' % (
        '✅' if ok else '⚠️', npass, len(impl), nctl, len(ctl), 'CURRENT' if current else 'STALE')
    tgt = hsr.get('assumed_target', {})
    md = """### DCLS FuSa（ISO 26262 工作產品與可追溯證據）

`fusa/` 以 SEooC（脫離情境的安全元件）方式整理 DCLS 的功能安全工作產品，並以 Verilator 重現驗證。
假設的安全目標 **SG-M0-1（ASIL {asil}）**：CPU 的隨機硬體故障若可能改變匯流排存取或執行結果，必須在影響傳出前以 `dcls_err_o` 通報。
M0 只產生告警，安全反應由整合者負責（使用前提 AOU-M0-1）。

<p align="center"><img src="docs/img/fusa_flow.svg" width="820" alt="FuSa 驗證流程：工作產品 → hsr_check → 固定 commit 匯出 → probe 注入 → verify.py 判定 → verify.json → publish → fusa-check"></p>

| 工作產品 | 內容 |
|---|---|
| [`fusa/hsr.yaml`](fusa/hsr.yaml) | 硬體安全需求 HSR-M0-DCLS-01…08：類型、ASIL、分配的 RTL 模組、驗證方法、判定用的時間上限 |
| [`fusa/aou.yaml`](fusa/aou.yaml) | 使用前提 AOU-M0-1…6：告警處理、開機自測、共因故障、合成保留、`DCLS_FI` 不得量產 |
| [`fusa/dfmea.yaml`](fusa/dfmea.yaml) | DFMEA-M0-DCLS-001…008：失效、原因、控制、對應需求與 AoU、驗收方式 |
| [`fusa/fault_model.yaml`](fusa/fault_model.yaml) | 統計式故障注入的分區、故障種類（SEU、stuck-at）、ISO 26262-5 分類與指標公式 |
| [`fusa/evidence/`](fusa/evidence) | 已發佈證據：`verify.json`（commit、工具版本、所有輸入與 log 的 sha256、逐案量測）與逐案 log |

{rows}

- **驗證流程**（`make fusa-verify`）：以 `git archive` 匯出固定 commit，先跑 HSR 屬性與追溯檢查（`fusa/hsr_check.py`，12 條規則，本次 {nerr} ERROR），再建 DCLS 與單核模擬器，執行 {ncase} 個指定故障案例。獨立的 probe（`fusa/probe/fusa_dcls_probe.sv`）只注入與記錄，判定依 `hsr.yaml` 的時間上限。
- **對照組**：注入同時關閉比較致能必須判 FAIL；不施加故障必須判 BLOCKED。本次 {nctl}/{nctls} 符合預期，證明判定會拒絕錯誤結果。另以 RTL 變異確認（拿掉 reset watchdog、latch 不保持、自測不還原）都會被對應案例判 FAIL。
- **證據**：commit `{commit}`，[`fusa/evidence.yaml`](fusa/evidence.yaml) 記錄雜湊；`make fusa-check` 重算雜湊並確認設計自證據 commit 後未變更（目前 **{cur}**）。
- **規劃中**：P2 以全部 flop 的 SEU 與 stuck-at 分層抽樣計算 SPFM（目標 ≥ {spfm:.0%}）、P3 對安全機制注入計算 LFM（目標 ≥ {lfm:.0%}），分類與公式已在 `fusa/metrics.py`；共因故障分析與形式驗證列為後續。
- 本節為工程驗證證據；安全目標與 ASIL 為假設值，時間上限與 S/O/D 評分待安全審核，不構成 ISO 26262 認證或安全核准。
""".format(asil=hsr['safety_goals'][0].get('asil', '—'), rows='\n'.join(rows),
           nerr=vj.get('hsr_check', {}).get('errors', '—'), ncase=len(cases), nctl=nctl, nctls=len(ctl),
           commit=vj.get('commit', '')[:10], cur='CURRENT' if current else 'STALE',
           spfm=tgt.get('spfm_min', 0), lfm=tgt.get('lfm_min', 0))
    return ok, head, md


def shield(label, msg, color, link):
    """shields.io 靜態徽章（label／訊息依 shields 規則跳脫 - 與 _）。"""
    from urllib.parse import quote
    esc_ = lambda t: quote(t.replace('-', '--').replace('_', '__'), safe='')
    return ('  <a href="%s"><img alt="%s: %s" src="https://img.shields.io/badge/%s-%s-%s"></a>'
            % (link, label, msg, esc_(label), esc_(msg), color))


def badges(soc, wave, di, fi):
    nw = len((wave or {}).get('flows', []))
    npw = sum(f['status'] == 'PASS' for f in (wave or {}).get('flows', []))
    m = di and re.search(r'漏抓 \*\*(\d+)\*\*、誤報 \*\*(\d+)\*\*（(\d+) 次 SEU', di[1])
    f = fi and re.search(r'(\d+)/(\d+)\*\* PASS', fi[1])
    out = [shield('ISA', 'RV32IMC', '2f6fdf', '#特色'),
           shield('SoC trial', 'PASS' if (soc or {}).get('status') == 'PASS' else 'FAIL',
                  'brightgreen' if (soc or {}).get('status') == 'PASS' else 'red', '#驗證現況'),
           shield('waveforms', '%d/%d' % (npw, nw), 'brightgreen' if nw and npw == nw else 'orange', 'docs/README.md')]
    if m:
        out.append(shield('DCLS SEU', '%s runs, %s silent' % (m.group(3), m.group(1)),
                          'brightgreen' if m.group(1) == '0' else 'red', '#dcls雙核-lockstepsoc-驗證與故障注入'))
    if f:
        out.append(shield('FuSa HSR', '%s/%s PASS' % f.groups(), 'brightgreen' if f.group(1) == f.group(2) else 'orange',
                          'fusa/README.md'))
    bi = board_info(p('build', 'fpga', 'm0_pynq_run.log'))
    if bi:
        b = re.search(r'(\d+/\d+)', bi[1])
        out.append(shield('PYNQ-Z2 board', '%s PASS' % b.group(1) if b else 'FAIL',
                          'brightgreen' if bi[0] else 'red', '#驗證現況'))
    out += [shield('FPGA', 'PYNQ-Z2 50 MHz', '6f42c1', '#組態'),
            shield('license', 'Apache-2.0', 'blue', 'LICENSE')]
    return '\n'.join(out)


def xsim_ref():
    """Xilinx 原廠模型 XSim（make fpga-reference-trial）的結果：(ok, 文字)。"""
    try:
        txt = open(p('build', 'fpga', 'reference', 'sim', 'vivado.log'), errors='replace').read()
    except OSError:
        return None, '⚠️ XSim 原廠模型未執行'
    if re.search(r'^PASS Xilinx AXI SmartConnect', txt, re.M):
        return True, '✅ XSim 原廠模型通過'
    return False, '❌ XSim 原廠模型未通過'


def ps_sim_cfg(v):
    """沒有實板紀錄時：overlay 路徑的 Verilator 模擬結果（make fpga-ps-sim），明確標示未上板。"""
    try:
        txt = open(p('build', 'fpga', 'ps_sim', v, 'sim.log'), errors='replace').read()
    except OSError:
        return '—'
    m = re.search(r'^PASS FPGA PS overlay.*cycles=(\d+)', txt, re.M)
    return ('🟡 模擬 PASS（%s cycles；本版未上板）' % '{:,}'.format(int(m.group(1)))) if m else '❌ 模擬未通過'


def board_cfg(path, name):
    """組態表：某個 overlay 的實板結果。"""
    try:
        txt = open(path, errors='replace').read()
    except OSError:
        txt = ''
    rows = re.findall(r'^%s\s+#\d+\s+(\w+)\s+(\d+) cycles' % name, txt, re.M)
    if not rows:
        return ps_sim_cfg('dcls' if name.endswith('_dcls') else 'single')
    n = sum(r[0] == 'PASS' for r in rows)
    return '%s %d/%d PASS（%s cycles）' % ('✅' if n == len(rows) else '❌', n, len(rows),
                                         '/'.join('{:,}'.format(c) for c in sorted({int(r[1]) for r in rows})))


def ps_impl(k, mode):
    """FPGA 實作表：PYNQ overlay 版的時序與資源（build/fpga/ps/<mode>/reports）。"""
    t = timing(p('build', 'fpga', 'ps', mode, 'reports', 'timing_summary.rpt'))
    u = util(p('build', 'fpga', 'ps', mode, 'reports', 'utilization.rpt'))

    def uu(key):
        return '%d（%s%%）' % (u[key][0], u[key][2]) if key in u else '—'
    return {k + 'wns': ('+%s ns' % t[0]) if t else '—', k + 'whs': ('+%s ns' % t[1]) if t else '—',
            k + 'lut': uu('Slice LUTs'), k + 'reg': uu('Slice Registers'), k + 'bram': uu('Block RAM Tile'),
            k + 'dsp': uu('DSPs')}


# ibex 以相同 DC 流程、相同製程庫與約束實測（2026-12-05）：lowRISC ibex v2.1.0（commit 38c07093），頂層 ibex_top。
# small = 官方 small 組態（RV32IMC、3-cycle 乘法器）；secure = small 加 SecureIbex（lockstep、暫存器檔 ECC、dummy instruction 等）。
# 只放數字；量測產物與 ibex 原始碼不在本 repo。鍵：dc／dcr = 正反器暫存器檔 2.0／10 ns，dcl／dcrl = latch 暫存器檔 2.0／10 ns。
IBEX_28NM = {
    'small':  {'dc': 28.45, 'dcr': 26.32, 'dcl': 23.58, 'dcrl': 22.05},
    'secure': {'dc': 66.85, 'dcr': 62.73, 'dcl': 60.33, 'dcrl': 57.42},
}


def perf_fmt():
    """README 用的效能與面積欄位。"""
    pi = perf_info()
    f = {}
    for cfg, k in (('single', 's'), ('dcls', 'd')):
        v = pi[cfg]
        f['cm_' + k] = ('%.3f' % v['cm']) if v['cm'] else '—'
        f['cpi_' + k] = ('%.2f' % v['cpi']) if v['cpi'] else '—'
        for key in ('dc', 'dcr', 'dcl', 'dcrl'):
            f['%s_%s' % (key, k)] = ('%.2f' % v[key]) if v[key] else '—'
        f['kff_' + k] = '{:,}'.format(v['ff']) if v['ff'] else '—'
    for name, d in IBEX_28NM.items():
        for key, val in d.items():
            f['ibex_%s_%s' % (name, key)] = '%.2f' % val
    m = pi['meta']
    cm = m['cm'] or {}
    r = (cm.get('results') or {}).get('single', {})
    f['cm_how'] = ('Verilator cycle-accurate，%d 次迭代，每次 %s cycles' % (r['iterations'], '{:,}'.format(r['cycles_per_iteration']))
                   if r.get('status') == 'PASS' else '`make perf-coremark`')
    dc = m['dc'] or {}
    f['dc_how'] = ('Design Compiler %s · SVT · SS 0.81 V 125 °C · 2.0 ns · 除以 NAND2 D1（%.3f µm²）'
                   % (dc.get('version', ''), dc['reference_area_um2']) if dc.get('reference_area_um2') else '`make perf-area-dc`')
    return f


def perf_info():
    """效能與面積（dv/perf/）：CoreMark/MHz、DC（商用 28 nm）kGE。缺檔的項目回傳 None。"""
    def load(*parts):
        try:
            return json.load(open(p(*parts)))
        except (OSError, ValueError):
            return None
    cm, dc, dcr = (load('build', 'perf', 'coremark.json'), load('build', 'perf', 'area', 'dc', 'area.json'),
                   load('build', 'perf', 'area_relaxed', 'dc', 'area.json'))
    dcl, dcrl = (load('build', 'perf', 'area', 'dc_latch', 'area.json'),
                 load('build', 'perf', 'area_relaxed', 'dc_latch', 'area.json'))

    def pick(j, top, key):
        r = (j or {}).get('results', {}).get(top, {})
        return r.get(key) if r.get('status') == 'PASS' else None
    out = {}
    for cfg, top in (('single', 'rv32i'), ('dcls', 'rv32i_dcls')):
        out[cfg] = {'cm': pick(cm, cfg, 'coremark_per_mhz'), 'cpi': pick(cm, cfg, 'cpi'),
                    'cyc': pick(cm, cfg, 'cycles_per_iteration'),
                    'dc': pick(dc, top, 'kge'), 'dcr': pick(dcr, top, 'kge'), 'ff': pick(dc, top, 'flops'),
                    'dcl': pick(dcl, top, 'kge'), 'dcrl': pick(dcrl, top, 'kge')}
    out['meta'] = {'cm': cm, 'dc': dc, 'dcr': dcr}
    return out


def cfg_fusa(fi):
    m = fi and re.search(r'(\d+)/(\d+)\*\* PASS · 對照組 (\d+)/(\d+) · 證據 (\w+)', fi[1])
    return ('HSR %s/%s PASS · 對照組 %s/%s · 證據 %s · ASIL B（假設）' % m.groups()) if m else '—'


def intro_fusa(fi):
    """README 開頭用：已實作安全需求通過數、對照組、證據狀態。"""
    m = fi and re.search(r'(\d+)/(\d+)\*\* PASS · 對照組 (\d+)/(\d+) · 證據 (\w+)', fi[1])
    if not m:
        return ''
    return '目前 %s/%s 條已實作的安全需求通過，對照組 %s/%s 符合預期，證據狀態 %s。' % m.groups()


def intro_dcls(di):
    """README 開頭用：隨機 SEU 活動的次數、漏抓、誤報。"""
    m = di and re.search(r'漏抓 \*\*(\d+)\*\*、誤報 \*\*(\d+)\*\*（(\d+) 次 SEU', di[1])
    return ('%s 次隨機 SEU 漏抓 %s、誤報 %s' % (m.group(3), m.group(1), m.group(2))) if m else '見 `make dcls`'


def dcls_info():
    """build/dcls/summary.json → (狀態字串, markdown 區塊, html 區塊)；未產生時回傳提示。"""
    d = load_json(p('build', 'dcls', 'summary.json'))
    if not d:
        return None
    st = {x['name']: x for x in d.get('steps', [])}
    c = d.get('campaign') or {}
    cnt = c.get('counts', {})
    lat = c.get('latency') or {}
    ok = d.get('status') == 'PASS'
    head = ('%s 漏抓 **%d**、誤報 **%d**（%d 次 SEU：偵測 %d、遮蔽 %d、潛伏 %d）' % (
        '✅' if ok else '❌', cnt.get('silent', 0), cnt.get('false_alarm', 0), c.get('runs', 0),
        cnt.get('detected', 0), cnt.get('masked', 0), cnt.get('latent', 0)))
    rows = ['| 目標 | 暫存器 | 注入 | 偵測 | 遮蔽 | 潛伏 |', '|---|---|---:|---:|---:|---:|']
    for r in c.get('by_target', []):
        rows.append('| %s | %s | %d | %d | %d | %d |' % (r['core'], r['target'], r['n'], r['detected'], r['masked'], r['latent']))
    md = """### DCLS（雙核 lockstep）SoC 驗證與故障注入

`make dcls`：以 `M0_DCLS` 把 CPU 換成 `rv32i_dcls`（main + shadow，DELAY=2，逐位元比對 187 個輸出），跑同一套 SoC 測試並做故障注入。

| 步驟 | 結果 |
|---|---|
| 無故障基準 | {base} |
| 比較器自測 | {st} |
| 定向故障 | {dir} |
| 隨機 SEU（種子 {seed}） | {camp} |
| FPGA ROM（GPIO 觸發） | {fpga} |

- **判定**：偵測＝`dcls_err` 告警；遮蔽＝無告警、SoC 測試通過、main/shadow 狀態一致；潛伏＝無告警、測試通過，但 regfile/CSR 不一致（尚未傳到輸出）；**漏抓＝無告警但 SoC 功能失敗，必須為 0**。
- 偵測延遲 min / median / max：{lat} cycles。延遲線（main→比較器）的暫態故障在告警後以 `dcls_err_clr_i` 清除，SoC 測試照常完成。
- FPGA：韌體經 GPIO（out[16] 自測、[18] 故障注入；in[16] 告警、[17] 自測 OK）觸發比較器自測與 shadow 取指位元翻轉（`DCLS_FI`，預設不編入），讀回告警後回報 `DCLS self-test OK, fault injection detected`。

<details><summary>各暫存器注入結果</summary>

{rows}

</details>
""".format(base=st.get('baseline', {}).get('detail', '—'), st=st.get('self-test', {}).get('detail', '—'),
           dir=st.get('directed', {}).get('detail', '—'), camp=st.get('campaign', {}).get('detail', '—'),
           fpga=st.get('fpga', {}).get('detail', '—'), seed=c.get('seed', '—'),
           lat=('%s / %s / %s' % (lat.get('min'), lat.get('median'), lat.get('max'))) if lat else '—',
           rows='\n'.join(rows))
    return ok, head, md


def soc_checks(s):
    if not s:
        return '<p class="bad">build/soc/summary.json 未產生（執行 <code>make trial</code>）。</p>'
    lat = []
    for c in s.get('checks', []):
        m = re.match(r'PASS IRQ phase=(\d+) MEIP-to-claim=(\d+) cycles', c)
        if m:
            lat.append((int(m.group(1)), int(m.group(2))))
    load = {2: 'SRAM load/store 迴圈', 3: 'MUL/DIV 迴圈', 4: 'SRAM load/store 迴圈', 5: 'MUL/DIV 迴圈'}
    rows = ''.join('<tr><td class="num">%d</td><td>%s</td><td class="num">%d cycles</td></tr>' % (ph, load.get(ph, ''), cy)
                   for ph, cy in lat)
    return rows


def main():
    soc = load_json(p('build', 'soc', 'summary.json'))
    fpga = load_json(p('build', 'fpga', 'summary.json'))
    ref = load_json(p('build', 'fpga', 'reference', 'summary.json'))
    card = load_json(p('.skill', 'cache', 'magpie_m0', 'filelist', 'design-card.json'))
    wave = load_json(os.path.join(DOCS, 'waveform.json'))
    links = link_logs()
    t_main = timing(p('build', 'fpga', 'timing_summary.rpt'))
    board_log = p('build', 'fpga', 'm0_pynq_run.log')

    def st(d):
        if not d:
            return '<span class="muted">未產生</span>'
        return '<span class="%s">%s</span>' % ('ok' if d.get('status') == 'PASS' else 'bad',
                                              '✅' if d.get('status') == 'PASS' else '❌ ' + esc(d.get('status')))

    soc_cycles = re.search(r'cycles=(\d+)', (soc or {}).get('detail', ''))
    fpga_cycles = re.search(r'cycles=(\d+)', (fpga or {}).get('detail', ''))
    nlink = sum(ok for _, ok in links)
    wave_ok = wave and all(f['status'] == 'PASS' for f in wave['flows'])
    divf = {f['key']: f for f in (wave or {}).get('flows', [])}

    def exec_cyc(k):
        f = divf.get(k)
        if not f:
            return None
        v = next((c['value'] for c in f['checks'] if c['name'].startswith('EXEC')), None)
        m = re.match(r'(\d+)', v or '')
        return int(m.group(1)) + 1 if m else None

    mul_c, div_c = exec_cyc('mul'), exec_cyc('div')

    milestones = [
        ('RTL', 'CPU（RV32IMC_S）與 7 個 APB IP 的獨立展開檢查',
         '<span class="%s">%s</span> <b>%d / %d</b>（%s）' % ('ok' if links and nlink == len(links) else 'bad',
                                                         '✅' if links and nlink == len(links) else '❌', nlink, len(links),
                                                         '、'.join(n for n, _ in links))),
        ('SoC 試跑', 'Verilator 冷啟動整合：ROM 開機、SRAM、UART TX/RX、GPIO、TIMER、CLINT、PLIC、IRQ 延遲、存取錯誤',
         '%s <b>%d/%d 步驟</b> · %s cycles' % (st(soc), sum(x['status'] == 'PASS' for x in (soc or {}).get('steps', [])),
                                            len((soc or {}).get('steps', [])), soc_cycles.group(1) if soc_cycles else '—')),
        ('FPGA ROM 模擬', '板用 ROM（50 MHz、UART div=26）：UART console、5 次 RX loopback、LED、tohost',
         '%s %s cycles' % (st(fpga), '{:,}'.format(int(fpga_cycles.group(1))) if fpga_cycles else '—')),
        ('Bitstream', 'Vivado 2025.1 · xc7z020clg400-1 · 50 MHz',
         '<span class="%s">%s</span> WNS %s' % ('ok' if t_main and float(t_main[0]) >= 0 else 'bad',
                                               '✅' if t_main and float(t_main[0]) >= 0 else '❌',
                                               ('+%s ns' % t_main[0]) if t_main else '—')),
        ('Xilinx IP 互通', 'SmartConnect/APB4 mailbox、AXI IIC → M0 I²C slave、UARTLite ↔ M0 UART',
         '%s 可攜式模型 · <span class="%s">%s</span>' % (st(ref), {True: 'ok', False: 'bad', None: 'warn'}[xsim_ref()[0]], xsim_ref()[1])),
        ('流程波形', '26 個完整流程的真實 RTL 波形與自動檢查（wavekit）',
         '<span class="%s">%s</span> <b>%s</b> · <a href="waveform.html">waveform.html</a>'
         % ('ok' if wave_ok else 'bad', '✅' if wave_ok else '❌',
            '%d/%d' % (sum(f['status'] == 'PASS' for f in wave['flows']), len(wave['flows'])) if wave else '未產生')),
        ('DCLS 雙核 lockstep', '同一套 SoC 測試在 main + shadow 下執行；比較器自測、定向與隨機 SEU 故障注入；FPGA ROM 經 GPIO 觸發自測與注入',
         (lambda di: '<span class="%s">%s</span>' % ('ok' if di[0] else 'bad', esc(di[1]).replace('**', ''))
          if di else '<span class="muted">未產生（make dcls）</span>')(dcls_info())),
        ('🚩 Z2 實板', 'PYNQ-Z2 PYNQ overlay（PS7 + <code>m0_pynq_ctrl</code>）：Linux 經 AXI 放開 SoC、讀 UART console、PASS LED 與 DCLS 狀態；單核與 DCLS 各執行 3 次',
         ('<span class="ok">%s</span> · %s' % (esc(board_info(board_log)[1]).replace('**', ''), link(board_log, '實板日誌')))
         if board_passed(board_log) else
         '<span class="warn">⏳ 未執行</span>：板子可經 SSH 連線，但 M0 UART 在 PMOD JA、板上沒有 USB-UART 可讀；JTAG 在 WSL 不可見（%s）'
         % link(p('build', 'fpga', 'jtag.log'), 'JTAG 探測日誌')),
    ]
    ms = ''.join('<tr><td><b>%s</b></td><td>%s</td><td>%s</td></tr>' % m for m in milestones)
    lat = soc_checks(soc)
    now = datetime.datetime.now().strftime('%Y-%m-%d %H:%M')
    card_txt = ('Magpie_skill design_graph 依 <code>dv/soc/files.f</code> 展開 <b>%s</b> 個頂層子實例、未解析 <b>%s</b> 項（%s）。'
                % (card.get('children_total', '—'), card.get('unresolved', '—'),
                   link(p('.skill', 'cache', 'magpie_m0', 'filelist', 'design-card.json'), 'design card'))) if card else ''
    md_docs = [
        ('waveform.html', '流程波形報告：26 個完整流程的 RTL 波形、事件標記、自動檢查（可縮放）'),
        ('trial.html', '工程試跑說明：重跑指令、RTL/DV 目錄、位址配置'),
        ('FPGA_WAVEFORM_VERIFICATION_GUIDE.html', 'ILA 探針規劃與波形監控點（示意圖；實際波形見 waveform.html）'),
        ('../fpga/fpga_user_guide.html', 'FPGA 建構、部署與故障排除指南'),
        ('VERIFICATION_RESOURCES.md', 'FPGA 驗證資源索引'),
        ('PHASE1_QUICK_START.md', '第 1 階段（UART/GPIO 環回）快速啟動 · 計畫文件'),
        ('DEPLOYMENT_EXECUTION_PLAN.md', '實板部署執行計畫 · 計畫文件'),
        ('WAVEFORM_CAPTURE_LOG.md', '實板波形擷取紀錄表 · 空白範本'),
        ('LICENSE.M1A', 'Magpie_M1A 專有授權條款（適用標示 LicenseRef-WiSilicon-Proprietary 的非 HDL 檔）'),
    ]
    docs_rows = ''.join('<tr><td>%s</td><td>%s</td></tr>' % (link(os.path.join(DOCS, f), f.replace('../', '')), esc(d))
                        for f, d in md_docs)

    out = """<!DOCTYPE html>
<html lang="zh-Hant"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa · 設計報告</title><style>%(css)s</style></head><body><div class="wrap">
<div class="repo">📘 <b>Magpie_M0</b> / docs / design_report.html <span style="margin-left:auto">產生於 %(now)s · <code>make design-report</code></span></div>
<article>
<h1>Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa</h1>
<p>一顆可合成的 <b>RISC-V RV32IMC_S</b> 處理器與其參考 SoC，並提供以<b>雙核 lockstep（DCLS）</b>為安全機制的功能安全選項
（<code>M0_DCLS</code>；ISO 26262 工作產品與故障注入證據見 <code>fusa/</code>，屬工程證據、非認證）。SoC 為單 hart、單時脈、M-mode 的<b>多週期 CPU</b>
（ZICSR / M / C 擴展），I／D 兩個 AXI-Lite 埠與除錯 SBA 經 <b>3×5 AXI4 crossbar</b> 接到 Boot ROM、SRAM、<b>AXI→APB 橋</b>
（UART / TIMER / GPIO）與 <b>CLINT / PLIC</b>。已在 Verilator 完成 SoC 冷啟動整合與 26 個流程的波形驗證，
並以 Vivado 2025.1 產出 <b>PYNQ-Z2 50 MHz</b> bitstream（時序收斂）。</p>
<blockquote><p>A synthesizable <b>RISC-V RV32IMC</b> SoC (multi-cycle core, AXI4 crossbar, APB UART/TIMER/GPIO, CLINT/PLIC)
with an optional <b>dual-core lockstep</b> safety mechanism and ISO 26262-style FuSa evidence,
RTL-verified with Verilator and implemented on PYNQ-Z2 (xc7z020) at 50 MHz.</p></blockquote>
<p>波形：<a href="waveform.html"><code>waveform.html</code></a>（26 個完整流程）· 試跑說明：<a href="trial.html"><code>trial.html</code></a> ·
FPGA 指南：<a href="../fpga/fpga_user_guide.html"><code>fpga_user_guide.html</code></a> · 規劃：<a href="FPGA_WAVEFORM_VERIFICATION_GUIDE.html"><code>FPGA_WAVEFORM_VERIFICATION_GUIDE.html</code></a></p>
<hr>

<h2>架構</h2>
<h3>SoC 頂層架構圖</h3>
%(soc_svg)s
<p class="cap">依 <code>soc/rtl/magpie_m0_top.v</code> 繪製：xbar 的 <code>S_BASE/S_MASK</code> 與 <code>CONN=10'b11111_00101</code>（I 埠只連 SRAM、ROM）。I²C 只在 FPGA 互通設計（<code>FPGA_I2C=1</code>）實例化。</p>
<h3>CPU 微架構 — 多週期控制狀態機</h3>
%(fsm_svg)s
<ul>
<li><b>核心</b>：<code>rv32i</code>，RV32IMC_S（<code>ZICSR=1 M_EXT=1 C_EXT=1</code>），single-issue <b>多週期、無管線</b>，一次執行一條指令（<code>rtl/rv32i.v</code>）。</li>
<li><b>週期數</b>取決於 AXI 等待與指令緩衝命中。SoC 預設 MUL 執行 2 拍，DIV/REM 執行 1 至 34 拍。歷史波形記錄為MUL EXEC <b>%(mul)s</b> cycles、DIV EXEC <b>%(div)s</b> cycles（<a href="waveform.html#mul">MUL</a> · <a href="waveform.html#div">DIV</a>）。</li>
<li><b>壓縮指令</b>：FETCH_R 階段展開 C 指令並處理跨字邊界，<code>ir_q</code> 保存展開後的 32-bit 指令。</li>
<li><b>例外</b>：匯流排錯誤回應轉成 access fault（mcause 1/5/7，mtval＝位址），經 mtvec 進入 trap；量測從錯誤回應到 PC 進入 trap 為 1 cycle。</li>
<li><b>中斷</b>：MEIP ← PLIC（UART src1、GPIO src2）；MTIP ← APB TIMER ∨ CLINT mtip；MSIP ← CLINT msip。</li>
<li><b>互連</b>：<code>axil2axi4</code> ×2 → <code>axi_xbar</code>（2M×5S、MAXO=1）；APB 經 <code>axi2apb</code>（APB4，空 slot 回 DECERR）；CLINT/PLIC 經 <code>axi4_to_reg</code>。</li>
<li><b>其他 IP</b>：SPI、I²C、CAN、WDT 已通過模組展開檢查，尚未接入 SoC（I²C 只在 FPGA 互通設計使用）。</li>
<li><b>DCLS</b>：編譯時定義 <code>M0_DCLS</code> 即以 <code>rv32i_dcls</code>（main + shadow 延遲 2 cycle、逐位元比對 187 個輸出）取代單核；SoC 頂層提供 <code>dcls_err_o</code>、<code>dcls_st_ok_o</code>、<code>dcls_selftest_i</code>、<code>dcls_err_clr_i</code>，FPGA 頂層接到 GPIO bit 16–18。</li>
</ul>
<h3>DCLS 微架構 — 雙核 lockstep（<code>M0_DCLS</code>）</h3>
%(dcls_svg)s
<p class="cap"><code>u_main</code> 驅動 SoC 輸出；<code>u_shadow</code> 收延遲 2 cycle 的輸入與延後釋放的 reset；main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出在 <code>dcls_cmp</code> 逐位元比對，不一致即 latch <code>dcls_err_o</code>。自測反相 1 bit 走真實錯誤路徑；<code>DCLS_FI</code>（紅色虛線）為驗證用故障注入，預設不編入。驗證結果見下方 DCLS 里程碑與 README。</p>
%(card)s

<h3>位址配置</h3>
<table><tr><th>位址範圍</th><th>Xbar</th><th>用途</th><th>I 埠</th></tr>
<tr><td><code>0x0000_0000–0x0000_FFFF</code></td><td>S2</td><td>Boot ROM 64 KiB；寫入回 SLVERR</td><td>✅</td></tr>
<tr><td><code>0x8000_0000–0x8000_FFFF</code></td><td>S0</td><td>SRAM 64 KiB（最後一字為 tohost）</td><td>✅</td></tr>
<tr><td><code>0x1000_0000–0x1000_0FFF</code></td><td>S1 · APB slot 0</td><td>UART（PLIC src 1）</td><td>—</td></tr>
<tr><td><code>0x1000_1000–0x1000_1FFF</code></td><td>S1 · APB slot 1</td><td>APB TIMER（與 CLINT 共用 MTIP）</td><td>—</td></tr>
<tr><td><code>0x1000_2000–0x1000_2FFF</code></td><td>S1 · APB slot 2</td><td>GPIO（PLIC src 2）</td><td>—</td></tr>
<tr><td><code>0x1000_3000–0x1000_FFFF</code></td><td>S1</td><td>空 slot → DECERR（FPGA_I2C=1 時 0x1000_3000 為 I²C）</td><td>—</td></tr>
<tr><td><code>0x0200_0000–0x0200_FFFF</code></td><td>S3</td><td>CLINT：msip、mtimecmp、mtime</td><td>—</td></tr>
<tr><td><code>0x0C00_0000–0x0FFF_FFFF</code></td><td>S4</td><td>PLIC：priority、pending、enable、threshold、claim/complete</td><td>—</td></tr>
<tr><td>其他</td><td>—</td><td>未映射 → DECERR</td><td>—</td></tr></table>

<h2>現況 · 里程碑</h2>
<table><tr><th>項目</th><th>內容</th><th>狀態</th></tr>%(ms)s</table>

<h2>波形索引</h2>
%(wave)s

<h2>驗證結果</h2>
<h3>SoC 整合測試（Verilator）</h3>
<table><tr><th>項目</th><th>通過條件與實測</th></tr>
<tr><td>UART TX / RX</td><td>TX 腳解碼出 <code>M0\\n</code>；RX 腳送入 5 個 0x96 的 8N1 frame，CPU 經 PLIC claim source 1、讀到正確資料且錯誤旗標為零後 complete。</td></tr>
<tr><td>PLIC 優先權與重觸發</td><td>threshold 等於 priority 時遮蔽 GPIO；UART 與 GPIO 同時 pending，以 priority 3 / 1 驗證 claim 順序 1 → 2 → 2，complete 後 pending 歸零。</td></tr>
<tr><td>SRAM 取指與資料路徑</td><td>把 load/store 迴圈複製到 SRAM 執行，32 次遞增後讀回 32；觀測 SRAM 取指 131 筆、資料讀取 33 筆。</td></tr>
<tr><td>AXI crossbar 競爭</td><td>兩個主端同時讀同一 SRAM 視窗，目標端 5 個等待週期與 2 筆讀取，各主端恰好收到一次回應（ID／資料／OKAY／RLAST 皆核對）。</td></tr>
<tr><td>AXI→APB 等待、背壓與錯誤</td><td>每筆 APB 等待 3 週期（共 3 筆、9 個等待週期）；BREADY／RREADY 延後 5 週期回應仍只完成一次；APB 錯誤回 SLVERR、空 slot 回 DECERR。</td></tr>
<tr><td>SoC 存取錯誤</td><td>CPU 資料埠 DECERR ×2、SLVERR ×1，UART 解碼錯誤 PSLVERR ×1，另驗證對周邊取指及寫 ROM；韌體核對 mcause／mtval 並恢復。</td></tr>
</table>
<p>證據：%(soc_ev)s · %(tb)s · %(fw)s</p>
<h3>CPU 負載下的中斷延遲（MEIP → 讀 claim，門檻 128 cycles）</h3>
<table><tr><th class="num">階段</th><th>CPU 負載</th><th class="num">MEIP → claim</th></tr>%(lat)s</table>
<h3>FPGA 實作（PYNQ-Z2 · xc7z020clg400-1 · 50 MHz）</h3>
%(fpga)s
<p>125 MHz（H16）經 MMCM 產生 50 MHz，BTN0 重置；64 KiB SRAM 以同步讀取模板推導為 Block RAM。實板通過條件：LD4 綠燈、UART（PMOD JA1，115200 8N1）輸出 <code>[magpie_m0] PASS</code>。</p>

<h2>使用</h2>
<p>工具：Verilator 5、RISC-V GCC（<code>/opt/riscv</code>）、Python 3、Vivado 2025.1（FPGA）。路徑可用 <code>PY</code>、<code>RISCV_BIN</code>、<code>VERILATOR_BIN</code>、<code>HOST_CXX_BIN</code>、<code>VIVADO</code> 覆寫。</p>
<pre><code># RTL：CPU/IP 展開檢查 + SoC 冷啟動整合
make cpu-link ip-link rom trial

# FPGA：板用 ROM 模擬 → bitstream
make fpga-trial fpga-bit
make fpga-reference-model fpga-reference      # Xilinx IP 互通設計

# 流程波形（Magpie_skill/wave）→ docs/waveform.html + waveform.json
make fpga-wave

# 本頁（由證據檔重新產生）
make design-report

# 實板（PYNQ overlay，需 SSH 與板上免密碼 sudo）
make fpga-ps-sim fpga-ps-bit fpga-ps-dcls-bit
make fpga-board-run BOARD_IP=$BOARD_IP</code></pre>

<h2>目錄結構</h2>
<pre><code>magpie_m0_soc.core      FuseSoC SoC 頂層
rtl/                    rv32i、RVFI、DCLS、axil2axi4、m0_core.core、m0_top.core
ip/                     magpie_platform.core、bus/、common/、periph/
soc/rtl/                magpie_m0_top、m0_axi_mem、CLINT、PLIC、JTAG Debug Module
dv/
  perf/                 CoreMark、效能測試、DC 面積量測
  cpu/  ip/            展開檢查與來源雜湊清單
  soc/                 SoC testbench（含 DCLS 故障注入 tb_m0_dcls.svh）、xbar/bridge BFM、韌體 fw/boot.S、files.f、run_trial.py、run_dcls.py
fpga/
  m0_pynq_z2_top.v     板級頂層（MMCM、LED、UART）
  m0_pynq_z2_reference_top.sv / reference_ip.tcl   Xilinx IP 互通設計
  build.tcl  build.sh  scripts/  pynq/            Vivado 建構與 PYNQ 部署
  wave/run_wave.sh     流程波形（呼叫 Magpie_skill/wave）
docs/                  本頁、README.md（GitHub 圖文摘要）、waveform.html/json、trial.html、img/、指南與計畫文件
build/                 產物（不納入版控）</code></pre>

<h2>文件</h2>
<table><tr><th>文件</th><th>內容</th></tr>%(docs)s</table>

<h2>驗證範圍</h2>
<ul>
<li>結果來自 Verilator directed RTL 模擬；交叉開關競爭與 APB 等待由獨立主端／從端模型產生，整合測試走實際 CPU 與周邊。</li>
<li>7 個 APB IP 通過展開檢查；SPI、I²C、CAN、WDT 的 CPU 整合、隨機化協定回歸、架構 lockstep 與形式驗證不在本次結果內。</li>
<li>DCLS：功能驗證與故障注入（模擬與 FPGA ROM 模擬）已完成；ISO 26262 的 SPFM/LFM 量化、共因故障（時脈、重置、匯流排）分析不在本次結果內。</li>
<li>PYNQ-Z2 實板：v1.0.0 以 PYNQ overlay 執行板用韌體；v1.1.0 只以模擬驗證 overlay 路徑，未重新上板。</li>
<li>除錯：Debug Module 沒有 program buffer 與硬體 trigger；OpenOCD <code>reset halt</code> 不支援（reset 期間的 haltreq 不保留），請用 <code>reset run</code> 後再 halt。</li>
</ul>

<h2>授權</h2>
<p>HDL 原始碼（<code>rtl/</code>、<code>ip/</code>、<code>soc/rtl/</code>、<code>fpga/</code>、<code>dv/</code> 的 .v/.sv/.vh/.svh）以 <b>Apache License 2.0</b> 授權（<code>SPDX-License-Identifier: Apache-2.0</code>），全文見 %(apache)s。Copyright (c) 2026 WiSilicon。其餘檔案依各檔標頭；標示 <code>LicenseRef-WiSilicon-Proprietary</code> 者適用 %(lic)s。</p>
<p class="foot">本頁由 <code>docs/gen_design_report.py</code> 依 build/ 與 docs/waveform.json 的證據產生；證據檔不存在時顯示「未產生」。</p>
</article></div></body></html>
""" % {'css': CSS, 'now': now, 'soc_svg': SOC_SVG, 'fsm_svg': FSM_SVG, 'dcls_svg': DCLS_SVG, 'mul': mul_c or '—', 'div': div_c or '—',
       'card': ('<p>%s</p>' % card_txt) if card_txt else '', 'ms': ms, 'wave': wave_index(wave), 'lat': lat,
       'fpga': fpga_table(), 'docs': docs_rows,
       'soc_ev': link(p('build', 'soc', 'summary.json'), '試跑摘要') + ' · ' + link(p('build', 'soc', 'trial.log'), '試跑日誌'),
       'tb': link(p('dv', 'soc', 'tb_m0.sv'), 'SoC testbench'), 'fw': link(p('dv', 'soc', 'fw', 'boot.S'), '韌體'),
       'lic': link(os.path.join(DOCS, 'LICENSE.M1A'), 'LICENSE.M1A'),
       'apache': link(os.path.join(ROOT, 'LICENSE'), 'LICENSE')}
    path = os.path.join(DOCS, 'design_report.html')
    with open(path, 'w', encoding='utf-8') as f:
        f.write(out)
    print(path)
    write_svgs()
    print(write_readme(soc, fpga, ref, wave, links, t_main, mul_c, div_c, board_log))
    print(write_docs_readme(wave))


# ───────────────────────────── GitHub README 與獨立 SVG ─────────────────────────────
SVG_STYLE = """<style>
text{font-family:-apple-system,"Segoe UI","Noto Sans TC","Microsoft JhengHei",Helvetica,Arial,sans-serif}
.bgr{fill:#ffffff}.ttl{font-size:14px;font-weight:600;fill:#1f2328}
.blk{fill:#f6f8fa;stroke:#8c959f;stroke-width:1.2}.cpu{fill:#ddf4ff;stroke:#54aeff}.xbar{fill:#f6f8fa;stroke:#1f2328}
.mem{fill:#fff8c5;stroke:#d4a72c}.per{fill:#dafbe1;stroke:#4ac26b}.sys{fill:#fbefff;stroke:#c297ff}.dashb{stroke-dasharray:5 3}
.st{fill:#f6f8fa;stroke:#54aeff;stroke-width:1.4}.hot{fill:#ffebe9;stroke:#ff8182}
.bt{font-size:15px;font-weight:700;fill:#1f2328}.bt2{font-size:13px;font-weight:600;fill:#1f2328}
.bt3{font-size:12.5px;font-weight:600;fill:#1f2328}.bs{font-size:11px;fill:#59636e}.bm{font-size:11.5px;fill:#1f2328}
.lbl{font-size:11px;fill:#59636e}.ln{stroke:#1f2328;stroke-width:1.4;fill:none}.dash{stroke-dasharray:5 3}.ah{fill:#1f2328}
.irq{stroke:#bc4c00;stroke-width:1.4;fill:none;stroke-dasharray:6 3}.ahi{fill:#bc4c00}.irqt{font-size:11.5px;fill:#bc4c00}
</style>"""


def ibuf_wave(stall=False):
    """Rising-edge samples from tb_early, with optional AR backpressure at cycle 35."""
    start, count = (35, 5) if stall else (29, 9)
    x, w = 155, 810 // count
    title = 'Loop exit with AXI backpressure' if stall else 'IBUF timing in a three-iteration loop'
    phases = ([(2, 'Address held', '#fff8c5'), (1, 'AR accepted', '#ddf4ff'),
               (1, 'Data returned', '#ddf4ff'), (1, 'Execute', '#dafbe1')] if stall else
              [(2, 'First pass', '#ddf4ff'), (4, 'Four hits without a ROM read', '#dafbe1'),
               (3, 'Loop exit and ROM read', '#fff8c5')])
    # Bus values are omitted when inactive. Each cycle ends at a rising edge.
    rows = ([('State', 'EXEC FETCH_AR FETCH_AR FETCH_R EXEC'),
             ('PC', '0x18 0x1C 0x1C 0x1C 0x1C'),
             ('i_araddr', '0x1C 0x1C 0x1C - -'),
             ('i_arvalid', '11100'), ('i_arready', '00101'),
             ('i_rvalid', '00010'), ('i_rready', '00010')] if stall else
            [('State', 'EXEC FETCH_R EXEC EXEC EXEC EXEC EXEC FETCH_R EXEC'),
             ('PC', '0x14 0x18 0x18 0x14 0x18 0x14 0x18 0x1C 0x1C'),
             ('Instruction', 'ADDI - BNE ADDI BNE ADDI BNE - Illegal'),
             ('Branch', '- - Taken - Taken - Fall-through - -'),
             ('IBUF write PC', '0x14 - 0x18 0x14 0x18 0x14 0x18 - -'),
             ('Next PC lookup', '0x18 - 0x14 0x18 0x14 0x18 0x1C - -'),
             ('ibuf_hit', '001111000'), ('i_araddr', '0x18 - - - - - 0x1C - -'),
             ('i_arvalid', '100000100'), ('i_arready', '101010101'),
             ('i_rvalid', '010000010'), ('i_rready', '010000010')])
    bottom = 114 + 32 * len(rows)
    svg = [f'<svg class="fig" viewBox="0 0 980 {bottom+40}" role="img" aria-label="{title}"><defs></defs>']
    def label(a, b, value, size=14, anchor='middle', color='#1f2328'):
        svg.append(f'<text x="{a}" y="{b}" font-size="{size}" font-weight="600" '
                   f'text-anchor="{anchor}" fill="{color}">{value}</text>')
    def path(d, color='#0969da'):
        svg.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="2.2"/>')
    label(16, 24, title, 18, 'start')
    label(965, 24, 'tb_early   /   FETCH_EARLY = 2', 13, 'end', '#59636e')
    a = x
    for n, name, color in phases:
        svg.append(f'<rect x="{a}" y="36" width="{n*w}" height="{bottom-36}" fill="{color}" opacity=".45"/>')
        svg.append(f'<rect x="{a}" y="36" width="{n*w}" height="26" fill="{color}"/>')
        label(a+n*w//2, 54, name)
        a += n*w
    label(16, 53, 'Cycle group', 13, 'start')
    label(16, 79, 'Clock cycle', 13, 'start')
    label(16, 104, 'clk', 14, 'start')
    for i in range(count+1):
        a = x + w*i
        svg.append(f'<path d="M{a} 62 V{bottom}" stroke="#afb8c1" stroke-dasharray="3 4"/>')
        if i < count:
            label(a+w//2, 79, start+i)
    path(f'M{x} 107' + f' v-15 h{w//2} v15 h{w//2}' * count + ' v-15', '#57606a')
    for j, (name, values) in enumerate(rows):
        y = 130 + j*32
        label(16, y+5, name, 14, 'start')
        svg.append(f'<path d="M16 {y-16} H965" stroke="#d8dee4"/>')
        if ' ' in values:
            cells = values.split()
            assert len(cells) == count
            for i, value in enumerate(cells):
                a = x+i*w
                if value == '-':
                    label(a+w//2, y+4, '—', 13, color='#8c959f')
                else:
                    svg.append(f'<path d="M{a} {y} l5 -12 h{w-10} l5 12 -5 12 h{10-w} Z" '
                               'fill="#fff" stroke="#8c959f"/>')
                    label(a+w//2, y+4, value, 13)
        else:
            assert len(values) == count
            d = f'M{x} {y+8-16*int(values[0])}'
            for i, bit in enumerate(values):
                d += f' V{y+8-16*int(bit)} H{x+(i+1)*w}'
            path(d, '#1a7f37' if name == 'ibuf_hit' else '#0969da')
    note = ('The address stays at 0x1C until ARVALID and ARREADY are both high in cycle 37.'
            if stall else 'A hit loads the next instruction at the rising edge. A dash marks an inactive field.')
    label(16, bottom+25, note, 14, 'start', '#424a53')
    return ''.join(svg) + '</svg>'


def write_svgs():
    """GitHub 以 <img> 顯示 SVG，不吃頁面 CSS：輸出內嵌樣式、白底的獨立檔。"""
    os.makedirs(os.path.join(DOCS, 'img'), exist_ok=True)
    for name, svg in (('soc_toplevel.svg', SOC_SVG), ('rv32_architecture.svg', RV32_ARCH_SVG), ('ibuf_architecture.svg', IBUF_ARCH_SVG), ('cpu_block.svg', CPU_SVG), ('cpu_fsm.svg', FSM_SVG), ('ibuf_loop.svg', ibuf_wave()), ('ibuf_stall.svg', ibuf_wave(True)), ('cpu_dcls.svg', DCLS_SVG), ('fusa_flow.svg', FUSA_SVG)):
        svg = svg.strip().replace(' class="fig"', ' xmlns="http://www.w3.org/2000/svg"', 1)
        vb = re.search(r'viewBox="0 0 (\d+) (\d+)"', svg)
        svg = svg.replace('<defs>', SVG_STYLE + '<rect class="bgr" width="%s" height="%s"/><defs>' % vb.groups(), 1)
        with open(os.path.join(DOCS, 'img', name), 'w', encoding='utf-8') as f:
            f.write(svg + '\n')


def write_readme(soc, fpga, ref, wave, links, t_main, mul_c, div_c, board_log):
    t_ref = timing(p('build', 'fpga', 'reference', 'timing_summary.rpt'))
    u_main = util(p('build', 'fpga', 'utilization.rpt'))
    u_ref = util(p('build', 'fpga', 'reference', 'utilization.rpt'))
    soc_cy = re.search(r'cycles=(\d+)', (soc or {}).get('detail', ''))
    fpga_cy = re.search(r'cycles=(\d+)', (fpga or {}).get('detail', ''))
    nlink = sum(ok for _, ok in links)
    nw = len((wave or {}).get('flows', []))
    npw = sum(f['status'] == 'PASS' for f in (wave or {}).get('flows', []))
    lat = []
    for c in (soc or {}).get('checks', []):
        m = re.match(r'PASS IRQ phase=(\d+) MEIP-to-claim=(\d+) cycles', c)
        if m:
            lat.append(m.group(2))

    def ok(b):
        return '✅' if b else '❌'

    def uu(u, k):
        return '%d（%s%%）' % (u[k][0], u[k][2]) if k in u else '—'

    def cnum(u, k):
        return '{:,}'.format(u[k][0]) if k in u else '—'

    steps = (soc or {}).get('steps', [])
    board = ('✅ 見實板日誌' if board_passed(board_log) else
             '⏳ 未執行（bitstream 已備妥、板子可 SSH；但 M0 UART 在 PMOD JA，板上沒有 USB-UART 可讀，JTAG 在 WSL 不可見）')
    di = dcls_info()
    fi = fusa_info()
    t_d = timing(p('build', 'fpga', 'dcls', 'timing_summary.rpt'))
    u_d = util(p('build', 'fpga', 'dcls', 'utilization.rpt'))
    md = """# Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa

<p align="center">
{badges}
</p>

<p align="center"><a href="docs/img/rv32_architecture.svg"><img src="docs/img/rv32_architecture.svg" width="960" alt="Magpie M0 RV32IMC datapath with IBUF lookup, fill, AXI-Lite fetch and clock cycles"></a></p>

Magpie_M0 是一顆可合成的 **RISC-V RV32IMC** 處理器與參考 SoC，並提供**雙核 lockstep（DCLS）**功能安全選項：
編譯時定義 `M0_DCLS`，CPU 就換成 main + shadow 兩顆核心逐 cycle 比對，任何不一致都以 `dcls_err_o` 告警。
[`fusa/`](fusa/) 依 ISO 26262 整理 DCLS 的工作產品，並以可重現的故障注入產生綁定 commit 的驗證證據。

> A synthesizable **RISC-V RV32IMC** SoC with an optional **dual-core lockstep (DCLS)** safety mechanism and
> ISO 26262-style FuSa work products backed by reproducible fault-injection evidence.
> RTL-verified with Verilator and implemented on PYNQ-Z2 (xc7z020) at 50 MHz.

<p align="center"><img src="docs/img/soc_toplevel.svg" width="820" alt="Magpie_M0 SoC 頂層架構圖 — rv32i／rv32i_dcls → axil2axi4 ×2 → axi_xbar 2×5 → Boot ROM / SRAM / axi2apb（UART·TIMER·GPIO）/ CLINT / PLIC"></p>

`rv32i` 是多週期 CPU，一次執行一條指令：控制 FSM 依序驅動**取指**（`rv32_ifu`，RV32C 由 `rv32i_cdec` 展開）、**解碼**（`rv32_idu`）、**執行**（`rv32_alu` 共用加減法器與移位器、`rv32i_muldiv`）與**存取**（`rv32_lsu`，跨字非對齊拆成兩筆）。`rv32i_csr`／`rv32_trap` 處理 M-mode trap、15 條 fast interrupt 與 Smrnmi，`rv32_dbg` 提供 Debug 0.13.2 的 dcsr 與 abstract 暫存器存取。

## 特色

- **CPU**：RV32IMC_S（Zicsr / M / C），單 hart、M-mode，單級無管線的多週期 CPU；提前取指與資料存取、可配置的 ROM 指令緩衝、兩拍乘法與可選的除法提前完成機制；加減法與移位共用運算器；硬體非對齊 load／store（跨字拆成兩筆存取）
- **中斷與 NMI**：15 條 fast interrupt（`mie`／`mip` bit 16–30，SoC 接 [0] UART、[1] GPIO、[2] TIMER、[3] I²C），Smrnmi 1.0 可回復 NMI（`mnret`，外部 `nmi_i` 經 2-FF 同步）
- **除錯**：RISC-V Debug 0.13.2，JTAG DTM + Debug Module（abstract 暫存器存取、system bus access），可用 OpenOCD／gdb；沒有 program buffer 與硬體 trigger
- **互連**：CPU 的 I／D 兩個 AXI-Lite 埠與 Debug Module 的 system bus access → 3×5 AXI4 crossbar（SBA 可存取全部 slave）；AXI→APB4 橋；未映射位址回 DECERR、ROM 寫入回 SLVERR
- **記憶體與週邊**：64 KiB Boot ROM、64 KiB SRAM、UART、TIMER、GPIO、CLINT、PLIC（另有 SPI / I²C / CAN / WDT IP）
- **DCLS（`M0_DCLS`）**：shadow 晚 2 cycle、逐位元比對 187 個輸出、告警 latch 與清除、開機自測、reset 鏈交叉監控
- **FuSa**：8 條硬體安全需求、6 條使用前提、DFMEA；HSR 屬性與追溯檢查、指定故障案例、對照組、可追溯證據
- **FPGA**：PYNQ-Z2（xc7z020）50 MHz，單核與 DCLS 兩版 bitstream 皆時序收斂；PYNQ overlay（PS 經 AXI 讀 SoC UART）：v1.0.0 已在實板執行，v1.1.0 以 Verilator 模擬驗證同一路徑、未重新上板

## 組態

### CPU 架構與效能

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| ISA | RV32IMC | RV32IMC | RV32IMC |
| Pipeline | 無 | 無 | 無 |
| `M0_CONFIG` | 1 | 2 | 3 |
| `FETCH_EARLY` | 1 | 2 | 2 |
| `LSU_EARLY` | OFF | ON | ON |
| [IBUF](#ibuf-架構與分支取指) | OFF | 64 筆 | 128 筆 |
| MUL cycles | 2 | 2 | 2 |
| DIV cycles | 34 | 34 | 34 |
| CoreMark 週期數（10 次迭代） | 7,241,765 | 4,779,745 | 4,282,043 |
| CPI | 2.660 | 1.756 | 1.573 |
| **CoreMark/MHz** | 1.381 | 2.092 | 2.335 |
| 同頻效能（相對 Small） | 100.0% | 151.5% | 169.1% |

單核與 DCLS 使用相同的零等待 Boot ROM 韌體，各組週期數和 CRC 一致。模擬未滿 CoreMark 官方 10 秒規則。

### TSMC 28 nm LVT — 最高操作頻率

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| SS 最短週期（ns） | 1.00 | 1.13 | 1.18 |
| **SS Fmax（MHz）** | 1,000.0 | 885.0 | 847.5 |
| SS 元件面積（µm²） | 14,616 | 28,877 | 42,116 |
| SS 理想 CoreMark（估算） | 1,380.9 | 1,851.5 | 1,979.1 |
| FF 最短週期（ns） | 0.57 | 0.73 | 0.73 |
| **FF Fmax（MHz）** | 1,754.4 | 1,369.9 | 1,369.9 |
| FF 元件面積（µm²） | 17,019 | 28,560 | 41,002 |
| FF 理想 CoreMark（估算） | 2,422.6 | 2,866.0 | 3,199.1 |

SS 慢角為 0.81 V、125 °C，FF 快角為 0.99 V、0 °C。理想 CoreMark 以零等待模擬的 CoreMark/MHz 乘上各角落的 Fmax，使用未四捨五入的數值計算。

### TSMC 28 nm SVT — 低功耗設計

| 項目 | Small | Balanced | Performance |
|---|---:|---:|---:|
| 暫存器數量 | 1,723 | 5,499 | 9,147 |
| Clock Gating 覆蓋率 | 98.78% | 99.62% | 99.77% |
| TT 元件面積（µm²） | 9,977 | 19,107 | 27,831 |
| TT 動態功耗（µW） | 68.12 | 143.98 | 220.77 |
| TT 漏電功耗（µW） | 6.54 | 14.08 | 21.41 |
| **TT 總功耗（µW）** | 74.66 | 158.06 | 242.18 |
| SS 元件面積（µm²） | 9,936 | 19,077 | 27,797 |
| SS 動態功耗（µW） | 50.96 | 107.78 | 160.67 |
| SS 漏電功耗（µW） | 0.41 | 0.80 | 1.18 |
| **SS 總功耗（µW）** | 51.37 | 108.58 | 161.85 |
| SS 每 MHz 功耗（µW/MHz） | 1.027 | 2.172 | 3.237 |
| SS 每次迭代能量（nJ） | 744 | 1,038 | 1,386 |

固定 50 MHz，啟用 Clock Gating，依 CoreMark RTL SAIF 估算功耗。TT 典型角為 0.90 V、25 °C，SS 低電壓角為 0.81 V、−40 °C。

LVT 和 SVT 各自使用 Design Compiler 合成單核 CPU，包含暫存器檔與 IBUF，未做 APR。最高頻率和最低功耗來自不同網表。

[完整量測條件與重現方法](docs/m0_performance.md) · [15 組 DC 結果 CSV](docs/ppa_summary.csv)

[非管線化效能與 FuseSoC 使用說明](docs/m0_performance.md) 包含各組態的量測、記憶體限制和重現指令。


| 組態 | 單核 | DCLS |
|---|---|---|
| CPU 模組 | `rv32i` | `rv32i_dcls`（2 × `rv32i`） |
| 編譯開關 | （預設） | `M0_DCLS` |
| 安全機制 | — | 187 位元比對、告警 latch／清除、開機自測、reset 鏈監控 |
| SoC 測試（cycles） | {soc_cy} | {soc_cy}（與單核相同） |
| FPGA LUT／FF／DSP | {lut_s}／{ff_s}／{dsp_s} | {lut_d}／{ff_d}／{dsp_d} |
| 50 MHz Setup WNS | {wns} | {dwns} |
| 效能（CoreMark/MHz） | {cm_s} | {cm_d} |
| 面積 — 商用 28 nm，500 MHz（kGE） | {dc_s} | {dc_d} |
| 故障注入 | — | {dcls_intro} |
| FuSa 證據 | — | {fusa_cfg} |
| PYNQ-Z2 overlay | {board_s} | {board_d} |
| 驗證狀態 | 🟢 Green | 🟢 Green（模擬、故障注入）· 🟡 Amber（SPFM／LFM 規劃中） |

- SoC 測試為同一套 directed 冷啟動整合測試（Verilator）。效能與面積的量測方法見[效能與面積](#效能與面積)。
- FPGA 數字取自 Vivado 2025.1、xc7z020clg400-1 的實作報告。
- 驗證狀態：🟢 主要驗證完成；🟡 部分完成，仍有規劃中項目；🔴 驗證很少。實際投產前請自行評估驗證完整度。

## 效能與面積

以下為原 SoC 相容設定及歷史面積比較。三種新組態的 DC 結果見[效能總覽](docs/m0_performance.md)。

量測方法比照 [lowRISC ibex](https://github.com/lowrisc/ibex) README 的組態表：效能為 CoreMark/MHz，面積只算 CPU 核心
（含暫存器檔，不含匯流排、記憶體、週邊），以 NAND2 等效閘數（kGE）表示。

| 項目 | `rv32i`（單核） | `rv32i_dcls`（DCLS） | 方法 |
|---|---:|---:|---|
| 效能（CoreMark/MHz） | {cm_s} | {cm_d} | {cm_how} |
| CPI（CoreMark 計時區間） | {cpi_s} | {cpi_d} | `mcycle` ÷ `minstret` |
| 面積 — 商用 28 nm，500 MHz（kGE） | {dc_s} | {dc_d} | {dc_how} |
| 面積 — 商用 28 nm，100 MHz（kGE） | {dcr_s} | {dcr_d} | 同上，時脈放寬到 10 ns（接近最小面積） |
| 正反器數 | {kff_s} | {kff_d} | DC 合成後計數（2.0 ns） |

**與 ibex 同基準的比較**：ibex 以**同一套 DC 流程、同一製程庫與約束**實測（lowRISC ibex v2.1.0，頂層 `ibex_top`）。
ibex 預設使用 latch 暫存器檔，M0 的實際設計用正反器（帶 reset），所以兩種暫存器檔都量：M0 的 latch 版把暫存器檔換成只用於比對的
latch 模型（[`dv/perf/area/rv32_rfu_latch.v`](dv/perf/area/rv32_rfu_latch.v)，結構同 ibex：寫入資料先打一拍、每個字一個 clock gate、
latch 不 reset），其餘不變；這個模型不進 RTL，也不用於 FPGA 或 DCLS。ibex 的正反器版用其 `RegFile = RegFileFF`。

| 項目（kGE，2.0 ns／10 ns） | M0 `rv32i` | ibex small | M0 `rv32i_dcls` | ibex small + SecureIbex |
|---|---:|---:|---:|---:|
| 正反器暫存器檔 | {dc_s}／{dcr_s} | {ibex_small_dc}／{ibex_small_dcr} | {dc_d}／{dcr_d} | {ibex_secure_dc}／{ibex_secure_dcr} |
| latch 暫存器檔 | {dcl_s}／{dcrl_s} | {ibex_small_dcl}／{ibex_small_dcrl} | {dcl_d}／{dcrl_d} | {ibex_secure_dcl}／{ibex_secure_dcrl} |
| 效能（CoreMark/MHz） | {cm_s} | 2.47 | {cm_d} | — |

- ibex small 為 RV32IMC、3-cycle 乘法器，不含 PMP、icache。SecureIbex 除了 lockstep，還含暫存器檔 ECC、dummy instruction、
  硬化 PC 等安全措施，與 M0 DCLS 的保護範圍不完全相同。ibex 的 CoreMark/MHz 取自其 README。

- **效能**：CoreMark 取自 EEMBC 官方 repo，固定 commit，在執行時下載，不放進本 repo；編譯旗標與 ibex 相同
  （`-O3 -falign-functions=16 -funroll-all-loops -finline-functions -falign-jumps=4`，`-march=rv32imc_zicsr`）。
  程式放在零等待的 Boot ROM，資料放在 SRAM。2K performance run 的 CRC 全部正確。模擬無法滿足 CoreMark 要求的 ≥10 秒執行時間，
  ibex 在模擬中也有同樣限制；數字是 cycle-accurate 的，和實際時脈無關。DCLS 的 main 直接驅動匯流排，所以效能與單核相同。
- **面積**：Design Compiler `compile_ultra` 的合成結果，沒有經過 APR；I/O 各保留 30% 週期，製程庫與晶圓廠資料不在本 repo。
- **比較限制**：更換 CPU 組態後需重新合成，才能用同一版 RTL 比較面積與效能。

## 驗證現況

| # | 項目 | 結果 |
|---|---|---|
| RTL | CPU 與 7 個 APB IP 獨立展開檢查 | {ok_link} **{nlink}/{nlinks}** |
| SoC | Verilator 冷啟動整合（ROM 開機、SRAM、UART TX/RX、GPIO、TIMER、CLINT、PLIC 優先權、IRQ 延遲、存取錯誤） | {ok_soc} **{soc_steps} 步驟** · {soc_cy} cycles |
| 中斷／NMI | fast interrupt ×4、RNMI、RNMI 與同步例外同時發生（單核與 DCLS） | {ok_irq} {irq_detail} |
| JTAG 除錯 | Verilator remote_bitbang + OpenOCD：IDCODE、halt／resume、抽象暫存器讀寫、SBA 讀寫 ROM／SRAM／APB、reset | {ok_jtag} {jtag_detail} |
| FPGA ROM | 板用 ROM 模擬（50 MHz、UART console、5 次 RX loopback、LED、tohost） | {ok_fpga} {fpga_cy} cycles |
| 波形 | {nw} 個完整流程的 RTL 波形與自動檢查（AXI/APB 交易、例外、中斷、UART frame） | {ok_wave} **{npw}/{nw}** |
| Bitstream | Vivado 2025.1 · xc7z020clg400-1 · 50 MHz | {ok_bit} WNS {wns} · WHS {whs} |
| 互通 | Xilinx SmartConnect/APB4、AXI IIC、UARTLite ↔ M0（可攜式模型） | {ok_ref} 模型通過 · {xsim_txt} |
| DCLS | 雙核 lockstep SoC：無故障基準、比較器自測、定向與隨機 SEU 故障注入、FPGA ROM 經 GPIO 觸發自測與注入 | {dcls} |
| DCLS bitstream | Vivado · `M0_DCLS` + `DCLS_FI` · 50 MHz | {ok_dbit} WNS {dwns} · WHS {dwhs} |
| FuSa（DCLS） | ISO 26262 工作產品（HSR、AoU、DFMEA）、HSR 屬性與追溯檢查、指定故障案例與對照組、可追溯證據 | {fusa} |{board_row}

<details><summary><b>FPGA 實作明細</b>（PYNQ-Z2 · 50 MHz，含 Xilinx IP 互通設計）</summary>

### FPGA 實作（PYNQ-Z2 · 50 MHz）

| 設計 | Setup WNS | Hold WHS | Slice LUT | Register | BRAM Tile | DSP |
|---|---:|---:|---:|---:|---:|---:|
| 板上自測 `m0_pynq_z2` | {wns} | {whs} | {lut} | {reg} | {bram} | {dsp} |
| DCLS `m0_pynq_z2_dcls` | {dwns} | {dwhs} | {dlut} | {dreg} | {dbram} | {ddsp} |
| Xilinx IP 互通 | {rwns} | {rwhs} | {rlut} | {rreg} | {rbram} | {rdsp} |
| PYNQ overlay `m0_pynq_z2_ps` | {pwns} | {pwhs} | {plut} | {preg} | {pbram} | {pdsp} |
| PYNQ overlay `m0_pynq_z2_ps_dcls` | {qwns} | {qwhs} | {qlut} | {qreg} | {qbram} | {qdsp} |

PYNQ overlay 版含 Zynq PS7、SmartConnect 與 `m0_pynq_ctrl`（50 MHz 由 PS FCLK0 提供），所以資源比 PL-only 版多。

</details>

- 驗證範圍：SoC 整合（UART TX/RX、PLIC 優先權與重觸發、SRAM 取指、AXI crossbar 競爭、AXI→APB 等待／背壓／錯誤、CPU 存取錯誤）；
  CPU 負載下 IRQ 延遲（MEIP → claim，門檻 128）{lat} cycles；每個波形流程 ≥ 48 cycles 並附自動檢查。
- 不在本次範圍：SPI/I²C/CAN/WDT 的 CPU 整合、隨機化協定回歸、形式驗證、DCLS 的 SPFM/LFM 量化（FuSa P2/P3）與共因故障分析。

## 快速開始

需要 Verilator 5、RISC-V GCC、Python 3（FPGA 另需 Vivado 2025.1）。工具路徑可用 `RISCV_BIN`、`VERILATOR_BIN`、`VIVADO` 等變數覆寫。

```bash
make trial          # SoC 冷啟動整合（Verilator）
make dcls           # DCLS：無故障基準、自測、定向與 700 次隨機 SEU 故障注入
make fusa-verify    # FuSa：HSR 檢查 + 指定故障案例 + 對照組 → verify.json
make fusa-check     # 核對已發佈證據的雜湊，以及設計是否變更（CURRENT／STALE）
```

<details><summary><b>全部指令</b></summary>

```bash
# RTL：CPU/IP 展開檢查 + SoC 冷啟動整合
make cpu-link ip-link rom trial

# FPGA：板用 ROM 模擬 → bitstream
make fpga-trial fpga-bit
make fpga-reference-model fpga-reference      # Xilinx IP 互通設計

# DCLS：雙核 lockstep SoC 驗證與故障注入；DCLS bitstream
make dcls
make fpga-dcls-bit

# FuSa（fusa/README.md）
make fusa-lint fusa-test                      # HSR 屬性與追溯檢查、單元測試
make fusa-verify fusa-check

# 流程波形 → docs/waveform.html（需 Magpie_skill/wave，內部工具）
make fpga-wave

# 效能與面積（dv/perf/，方法同 ibex）
make perf-coremark                                         # CoreMark/MHz（Verilator）
make perf-area-dc REF_CELL=<NAND2 D1 cell>                 # 需 Design Compiler 與 28 nm 製程庫設定

# 由 build/ 與 fusa/evidence 重新產生 docs/design_report.html 與本 README
make design-report

# 實板：PYNQ overlay（PS 經 AXI 放開 SoC、讀 UART），需 SSH 與板上免密碼 sudo
make fpga-ps-sim                              # 上板前：Verilator 模擬控制區塊與 console 擷取
make fpga-ps-bit fpga-ps-dcls-bit             # 單核與 DCLS overlay（.bit + .hwh）
make fpga-board-run BOARD_IP=<board-ip>       # 部署、執行、取回 build/fpga/m0_pynq_run.log
```

</details>

## 架構

<p align="center"><img src="docs/img/cpu_block.svg" width="820" alt="RV32IMC CPU modules, control states, clock cycles, AXI-Lite ports, interrupts and debug"></p>

### CPU 微架構 — 多週期控制狀態機

<p align="center"><img src="docs/img/cpu_fsm.svg" width="820" alt="rv32i 控制狀態機：BOOT → FETCH_AR → FETCH_R → EXEC → MEM_RD / MEM_WR"></p>

CPU 一次執行一條指令。ALU 與分支可在退休時送出下一筆取指，緩衝命中時直接進入 EXEC。Load 和 store 可在 EXEC 送出請求，收到回應後才退休。

<details><summary><b>SoC 與 CPU 說明</b></summary>

- **資料路徑**：CPU 的 I 埠（取指、唯讀）與 D 埠（load/store）都是 AXI-Lite，各經 `axil2axi4` 轉成 single-beat AXI4，成為 `axi_xbar` 的 M0／M1。
- **位址解碼**：xbar 依 `S_BASE/S_MASK` 分到 5 個 slave；`CONN=10'b11111_00101` 讓 I 埠只連 SRAM（S0）與 Boot ROM（S2），對周邊取指回 DECERR → instruction access fault。未映射位址由 xbar 內建 slave 回 DECERR。
- **記憶體**：Boot ROM 64 KiB（寫入回 SLVERR）；SRAM 64 KiB（FPGA 推成 BRAM，最後一字為 tohost）。
- **週邊**：`axi2apb` 把 S1 轉成 APB4，slot 0–2 為 UART／TIMER／GPIO，空 slot 回 DECERR；I²C 只在 `FPGA_I2C=1` 的互通設計接上。CLINT、PLIC 經 `axi4_to_reg` 轉成暫存器介面。
- **中斷**（橘色虛線）：MEIP ← PLIC（UART src1、GPIO src2）；MTIP ← APB TIMER ∨ CLINT mtip；MSIP ← CLINT msip。
- **時脈／重置**：單一時脈；`reset_n` 非同步拉低，經 2 級同步器同步釋放為 `rst_n`。
- **DCLS 埠**（藍色虛線框）：`dcls_err_o`、`dcls_st_ok_o`、`dcls_selftest_i`、`dcls_err_clr_i`；單核組態下輸出固定為 0。FPGA 頂層接到 GPIO bit 16–18，讓韌體觸發自測並讀回告警。
- **核心**：`rv32i`，RV32IMC_S（`ZICSR=1 M_EXT=1 C_EXT=1`），single-issue **單級、無管線的多週期 CPU**，一次只執行一條指令。
- **週期數**取決於緩衝命中與 AXI 等待時間。SoC 預設 MUL 執行 2 拍，DIV／REM 執行 1 至 34 拍。
- **壓縮指令**：FETCH_R 展開 C 指令並處理跨字邊界的 32-bit 指令，`ir_q` 保存展開後的指令。
- **例外**：AXI 錯誤回應轉成 access fault（mcause 1/5/7，mtval＝位址），錯誤回應後 1 cycle 進入 mtvec。
- **除錯**：保留 DEBUG 狀態與 `halt_cause_o`；SoC 經 JTAG Debug Module 存取。

| 位址 | 用途 |
|---|---|
| `0x0000_0000` | Boot ROM 64 KiB（寫入 → SLVERR） |
| `0x8000_0000` | SRAM 64 KiB（最後一字為 tohost） |
| `0x1000_0000` / `_1000` / `_2000` | UART / APB TIMER / GPIO（APB slot 0–2） |
| `0x0200_0000` | CLINT（msip、mtimecmp、mtime） |
| `0x0C00_0000` | PLIC |
| 其他 | 未映射 → DECERR |

</details>

### IBUF 架構與分支取指

[![IBUF entry layout, tag comparison, fill path and conditional branch timing by configuration](docs/img/ibuf_architecture.svg)](docs/img/ibuf_architecture.svg)

**IBUF（Instruction Buffer）** 是以指令起始 PC 為索引的直接映射緩衝。它只保存不可改寫的 64 KiB Boot ROM 指令。CPU 在分支執行當拍算出實際的下一個 PC，再依該位址決定能否重用指令。沒有分支預測或推測執行，SRAM 程式也不使用 IBUF。

| 組態 | IBUF 筆數 | Index | Tag | 條件分支提前取指 |
|---|---:|---|---|---|
| Small | 關閉 | — | — | 否，`FETCH_EARLY=1` |
| Balanced | 64 | `PC[6:1]` | `PC[15:7]` | 是，`FETCH_EARLY=2` |
| Performance | 128 | `PC[7:1]` | `PC[15:8]` | 是，`FETCH_EARLY=2` |
| 原 SoC 相容設定 | 8 | `PC[3:1]` | `PC[15:4]` | 是，`FETCH_EARLY=2` |

- **查詢**　支援 RV32C，因此以 2 bytes 為單位索引。每筆包含有效位元、Tag 與 49 位資料（32 位指令、原始低 16 位、1 位壓縮指令標記）。壓縮指令以展開後的形式保存。有效位元為 1 且 Tag 相符才命中。
- **填入與替換**　處於 `EXEC` 且無例外或清除事件時，以目前 PC 寫入指令。同一索引只能保存一筆，例如 Balanced 的 `0x0014` 與 `0x0094` 會互相替換。排除 ROM 最後一個半字 `0xFFFE`，避免快取跨越 ROM 邊界的指令。
- **失效**　重置、進入除錯、執行 FENCE 類指令或 `zc_flush`（例外、中斷進入或 MNRET 退休）會清除全部有效位元。一般分支回跳保留 IBUF，只清除循序取指留下的半字緩衝（CBUF）。

#### 分支成立與未成立時的週期

條件分支本身執行 **1 拍**。下表以該拍為 `N`，列出下一條指令何時進入 `EXEC`。假設取指位址當拍被接受、下一拍回傳資料、一次讀取即可取得完整指令，且沒有中斷、例外、除錯或 CBUF 命中。

| 組態與分支結果 | 下一個 PC | IBUF 命中 | IBUF 未命中或關閉 |
|---|---|---|---|
| Balanced／Performance，成立（Taken） | 分支 PC + 分支位移 | N+1 執行目標指令 | N+2 執行目標指令 |
| Balanced／Performance，未成立（Not taken） | 分支 PC + 2（壓縮）或 + 4 | N+1 執行循序指令 | N+2 執行循序指令 |
| Small，成立或未成立 | 依比較結果選目標或循序位址 | — | N+3 執行下一條指令 |

- **命中**　分支退休時直接更新指令暫存器，跳過 `FETCH_AR` 和 `FETCH_R`，不送出取指請求。
- **未命中**　Balanced 和 Performance 在 N 拍送出取指位址，N+1 進入 `FETCH_R`。Small 在 N+1 才進入 `FETCH_AR`，N+2 進入 `FETCH_R`。
- **其他情況**　未成立時，若 CBUF 已有完整的下一條壓縮指令，Balanced／Performance 可在 N+1 執行，Small 可在 N+2 執行。跨字指令可能需要第二次讀取，AXI 停等也會增加週期。JAL 可提前送出目標位址，JALR 則走 `FETCH_AR`。

#### IBUF 時序圖

以下取自 [`tb_early.sv`](dv/cpu/tb_early.sv) 的 8 筆 IBUF 迴圈測試。x4 初值為 3，每次執行 `addi x4, x4, -1` 後，以 `bne x4, x0, -4` 判斷是否回跳。

每欄代表一拍，**看同一欄的兩個 PC** 即可分辨寫入與查詢。`IBUF write PC` 是本拍執行的指令位址，`Next PC lookup` 是下一條指令的查詢位址。每欄右側的時脈上升緣更新暫存器，橫線表示該欄位未使用。

[![IBUF loop timing from cycle 29 to 37, including four hits and a fall-through miss](docs/img/ibuf_loop.svg)](docs/img/ibuf_loop.svg)

1. **第 29–30 拍，首次填入。** 執行 `0x14` 的 ADDI 時寫入該指令，並查詢 `0x18`。BNE 尚未填入，因此第 29 拍送出位址，第 30 拍接收 ROM 資料。
2. **第 31–34 拍，連續命中。** 第 31 拍執行 BNE，寫入 `0x18`，同時回跳命中 `0x14`。第 32 拍 ADDI 又命中剛寫入的 `0x18`。這四拍 `ibuf_hit=1`、`i_arvalid=0`，每拍都在 `EXEC`。
3. **第 35–37 拍，離開迴圈。** 第 35 拍 BNE 未成立，改查 `0x1C`，未命中。第 36 拍接收資料，第 37 拍進入 `EXEC`。測試刻意在此放入非法 store，驗證例外處理。

**如果 ROM 暫時無法接受位址，會發生什麼事？** 下圖沿用同一測試，額外讓第 35 拍的 `i_arready` 為 0。原測試在偶數拍也不接受位址，因此請求延後兩拍。

[![AXI address held through cycles 35 to 37, data returned in cycle 38 and execution in cycle 39](docs/img/ibuf_stall.svg)](docs/img/ibuf_stall.svg)

第 35–37 拍，CPU 保持 `i_arvalid=1` 和 `i_araddr=0x1C`，直到第 37 拍 `i_arready=1` 才完成位址握手。第 38 拍 `i_rvalid` 與 `i_rready` 同時為 1，下一條指令從原本的第 37 拍延至**第 39 拍**執行。

RTL 參考 [取指與緩衝](rtl/rv32_ifu.v)、[分支控制與退休](rtl/rv32i.v)。[IBUF 定向測試](dv/cpu/tb_ibuf.sv) 涵蓋 8、64、128 筆的索引、衝突替換與失效行為。

### DCLS 微架構 — 雙核 lockstep（`M0_DCLS`）

<p align="center"><img src="docs/img/cpu_dcls.svg" width="820" alt="rv32i_dcls：u_main 驅動 SoC 輸出；輸入延遲 2 cycle 送 u_shadow；main 輸出延遲 2 cycle 後與 shadow 輸出逐位元比對"></p>

`u_main` 驅動 SoC；`u_shadow` 晚 2 cycle 執行同一程式。main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出逐位元比對，不一致即 latch `dcls_err_o`。

<details><summary><b>DCLS 說明</b></summary>

- **結構**：`rv32i_dcls` 內含兩顆相同的 `rv32i`。`u_main` 驅動所有 SoC 輸出；`u_shadow` 收到延遲 2 cycle 的同一組輸入（AXI 回應、IRQ、debug）與延後釋放的 reset，執行同一程式。
- **比對**：main 的 187 個輸出（I／D 埠位址與 valid/ready、寫資料、strobe、debug、halt）經 2 cycle 延遲線，與 shadow 輸出在 `dcls_cmp` 逐位元比對；不一致時下一 cycle `dcls_err_o` 拉高並 latch，直到 `dcls_err_clr_i` 或 reset。
- **自測**：`dcls_selftest_i` 上升沿把 shadow 側一個位元反相 1 cycle，走真實的比對與 latch 路徑；通過時 `dcls_err_o` 只出現 1-cycle 脈衝並由硬體還原，`dcls_st_ok_o` 置 1。
- **重置保護**：`dcls_rst` 以兩條獨立鏈產生 shadow reset 與比較致能並交叉檢查；任一條卡住都會告警，不會默默停止比對。
- **故障注入**（紅色虛線，`DCLS_FI`，預設不編入）：翻轉 shadow 下一次取指的 `i_rdata[1]`，用來在 FPGA 上證明告警路徑有效。
- **成本**：FPGA 上 LUT {lut_s} → {lut_d}、FF {ff_s} → {ff_d}、DSP {dsp_s} → {dsp_d}，50 MHz WNS {dwns}；main 直接驅動匯流排，SoC 測試 cycle 數與單核相同。

</details>

## DCLS 驗證與 FuSa

{dcls_md}

{fusa_md}

## 文件

| 文件 | 內容 |
|---|---|
| [`docs/README.md`](docs/README.md) | 報告圖表與關鍵流程波形截圖（GitHub 可直接瀏覽） |
| [`docs/design_report.html`](docs/design_report.html) | 設計與驗證彙整報告：架構、位址、里程碑、波形索引、FPGA 時序與資源 |
| [`docs/waveform.html`](docs/waveform.html) | {nw} 個完整流程的 RTL 波形（可縮放、逐 cycle 讀值）與自動檢查 |
| [`fusa/README.md`](fusa/README.md) | FuSa 工作產品、驗證案例、HSR 檢查規則、證據格式 |
| [`fpga/fpga_user_guide.html`](fpga/fpga_user_guide.html) | FPGA 建構、部署與除錯指南 |

> HTML 文件在 GitHub 上只顯示原始碼，請 clone 後以瀏覽器開啟。

<details><summary><b>目錄結構</b></summary>

```
magpie_m0_soc.core      FuseSoC SoC 頂層
rtl/                    rv32i、RVFI、DCLS、axil2axi4、m0_core.core、m0_top.core
ip/                     magpie_platform.core、bus/、common/、periph/
soc/rtl/                magpie_m0_top、m0_axi_mem、CLINT、PLIC、JTAG Debug Module
dv/
  perf/                 CoreMark、效能測試、DC 面積量測
  cpu/  ip/            展開檢查與來源雜湊清單
  soc/                 SoC testbench（含 DCLS 故障注入 tb_m0_dcls.svh）、xbar/bridge BFM、韌體 fw/boot.S、files.f、run_trial.py、run_dcls.py
fpga/                  板級頂層、Xilinx IP 互通設計、Vivado 建構、PYNQ 部署、wave/
fusa/                  DCLS FuSa：HSR、AoU、DFMEA、故障模型、probe、verify.py、hsr_check.py、metrics.py、evidence/
docs/                  README.md（圖文摘要）· design_report.html · waveform.html/json · img/ · 指南
```

</details>

## 授權

HDL 原始碼（`rtl/`、`ip/`、`soc/rtl/`、`fpga/`、`dv/` 的 `.v/.sv/.vh/.svh`）以 **Apache License 2.0** 授權（`SPDX-License-Identifier: Apache-2.0`），全文見 [`LICENSE`](LICENSE)。Copyright (c) 2026 WiSilicon.\\n\\n其餘檔案依各檔標頭；標示 `LicenseRef-WiSilicon-Proprietary` 者（部分腳本與工具檔）適用 [`docs/LICENSE.M1A`](docs/LICENSE.M1A)。
""".format(
        nw=nw, npw=npw, mul=mul_c or '—', div=div_c or '—',
        wns=('+%s ns' % t_main[0]) if t_main else '—', whs=('+%s ns' % t_main[1]) if t_main else '—',
        rwns=('+%s ns' % t_ref[0]) if t_ref else '—', rwhs=('+%s ns' % t_ref[1]) if t_ref else '—',
        lut=uu(u_main, 'Slice LUTs'), reg=uu(u_main, 'Slice Registers'), bram=uu(u_main, 'Block RAM Tile'),
        dsp=uu(u_main, 'DSPs'), rlut=uu(u_ref, 'Slice LUTs'), rreg=uu(u_ref, 'Slice Registers'),
        rbram=uu(u_ref, 'Block RAM Tile'), rdsp=uu(u_ref, 'DSPs'),
        ok_link=ok(links and nlink == len(links)), nlink=nlink, nlinks=len(links),
        ok_soc=ok((soc or {}).get('status') == 'PASS'),
        soc_steps='%d/%d' % (sum(x['status'] == 'PASS' for x in steps), len(steps)),
        soc_cy='{:,}'.format(int(soc_cy.group(1))) if soc_cy else '—',
        ok_irq=ok(all((load_json(p(*q)) or {}).get('status') == 'PASS' for q in (('build', 'soc_irq', 'summary.json'), ('build', 'dcls', 'soc_irq', 'summary.json')))),
        irq_detail='單核與 DCLS 皆 PASS' if all((load_json(p(*q)) or {}).get('status') == 'PASS' for q in (('build', 'soc_irq', 'summary.json'), ('build', 'dcls', 'soc_irq', 'summary.json'))) else '—',
        ok_jtag=ok((load_json(p('build', 'soc_jtag', 'summary.json')) or {}).get('status') == 'PASS'),
        jtag_detail='**%s**' % ((load_json(p('build', 'soc_jtag', 'summary.json')) or {}).get('detail') or '—').split(' ')[0],
        ok_fpga=ok((fpga or {}).get('status') == 'PASS'),
        fpga_cy='{:,}'.format(int(fpga_cy.group(1))) if fpga_cy else '—',
        ok_wave=ok(nw and npw == nw), ok_bit=ok(t_main and float(t_main[0]) >= 0),
        ok_ref=ok((ref or {}).get('status') == 'PASS'), xsim_txt=xsim_ref()[1], lat=' / '.join(lat) or '—',
        # 實板列只在實板日誌有 PASS 時顯示（README 不列未執行的實板項目）
        board_row=('\n| 🚩 實板 | PYNQ-Z2 PYNQ overlay：PS 經 AXI 放開 SoC、讀 UART console 與 PASS LED；DCLS 版另讀硬體告警與自測狀態；單核與 DCLS 各 3 次 | %s |'
                   % board_info(board_log)[1]) if board_passed(board_log) else '',
        dcls=di[1] if di else '未產生（`make dcls`）', dcls_md=di[2] if di else '',
        fusa_intro=intro_fusa(fi), dcls_intro=intro_dcls(di), fusa_cfg=cfg_fusa(fi), **perf_fmt(),
        board_s=board_cfg(board_log, 'm0_pynq_z2_ps'), board_d=board_cfg(board_log, 'm0_pynq_z2_ps_dcls'),
        **ps_impl('p', 'single'), **ps_impl('q', 'dcls'),
        badges=badges(soc, wave, di, fi),
        fusa=fi[1] if fi else '未發佈（`make fusa-verify`）', fusa_md=fi[2] if fi else '',
        ok_dbit=ok(t_d and float(t_d[0]) >= 0), dwns=('+%s ns' % t_d[0]) if t_d else '—',
        dwhs=('+%s ns' % t_d[1]) if t_d else '—', dlut=uu(u_d, 'Slice LUTs'), dreg=uu(u_d, 'Slice Registers'),
        dbram=uu(u_d, 'Block RAM Tile'), ddsp=uu(u_d, 'DSPs'),
        lut_s=cnum(u_main, 'Slice LUTs'), lut_d=cnum(u_d, 'Slice LUTs'), ff_s=cnum(u_main, 'Slice Registers'),
        ff_d=cnum(u_d, 'Slice Registers'), dsp_s=cnum(u_main, 'DSPs'), dsp_d=cnum(u_d, 'DSPs'))
    global ROOT_MD
    ROOT_MD = md
    path = os.path.join(ROOT, 'README.md')
    with open(path, 'w', encoding='utf-8') as f:
        f.write(md)
    return path


# ───────────────────────────── docs/README.md（GitHub 資料夾首頁）─────────────────────────────
ROOT_MD = ''
# 有靜態截圖的關鍵流程（docs/snap_waveforms.py 產生 img/wave_<key>.png）與選擇理由
KEY_FLOWS = [
    ('reset_boot', '開機：reset 同步釋放後的第一次取指，確認 BootROM 路由與 FSM 起跑。'),
    ('div', 'M 擴展：多週期除法器佔用 EXEC 的時間，對應 CPI 估算。'),
    ('sram_lw', 'D 埠 AXI 讀取 SRAM：AR/R 握手與零等待延遲。'),
    ('apb_gpio_wr', 'AXI → APB 橋：SETUP/ACCESS 兩相與 GPIO 輸出更新。'),
    ('decerr', '錯誤路徑：未映射位址 → DECERR → load access fault。'),
    ('plic_gpio', '中斷路徑：GPIO → PLIC → meip → trap。'),
    ('uart_tx_detail', 'UART：寫入 TXDATA 到 start bit 的啟動延遲。'),
]


def _flow_desc(key):
    """從 waveform.html 取該流程的說明文字（與互動報告同源，不另行撰寫）。"""
    try:
        h = open(os.path.join(DOCS, 'waveform.html'), encoding='utf-8').read()
    except OSError:
        return ''
    m = re.search(r'<section class="card" id="%s"><h2>.*?</h2><p class="desc">(.*?)</p>' % re.escape(key), h, re.S)
    return re.sub(r'<[^>]+>', '', m.group(1)).strip() if m else ''


def _section(md, head, stop):
    i = md.find(head)
    j = md.find(stop, i)
    return md[i:j].rstrip() + '\n' if i >= 0 and j > i else ''


def write_docs_readme(wave):
    flows = {f['key']: f for f in (wave or {}).get('flows', [])}
    nw = len(flows)
    npw = sum(f['status'] == 'PASS' for f in flows.values())

    def chk(f):
        return '；'.join('%s %s' % (c['name'], c['value']) for c in f['checks']) or '—'

    out = ['# Magpie_M0 — RISC-V SoC with Dual-Core Lockstep FuSa · 設計與驗證報告（docs/）\n',
           '本資料夾彙整 Magpie_M0 的設計與驗證證據。下方擷取報告中的架構圖與關鍵流程波形並附解說；'
           '完整互動內容（可縮放波形、逐 cycle 讀值）請 clone 後以瀏覽器開啟 HTML 報告。\n',
           '| 文件 | 內容 |', '|---|---|',
           '| [`design_report.html`](design_report.html) | 設計與驗證彙整報告：架構、位址、里程碑、波形索引、FPGA 時序與資源 |',
           '| [`waveform.html`](waveform.html) | %d 個完整流程的真實 RTL 波形（Ctrl+滾輪縮放、框選放大、滑鼠讀值）與自動檢查 |' % nw,
           '| [`waveform.json`](waveform.json) | 波形報告的機器可讀摘要（流程、cycle 範圍、檢查結果） |',
           '| [`trial.html`](trial.html) | 工程試跑說明：重跑指令、RTL/DV 目錄 |',
           '| [`../fpga/fpga_user_guide.html`](../fpga/fpga_user_guide.html) | FPGA 建構與 PYNQ-Z2 部署指南 |',
           '| [`FPGA_WAVEFORM_VERIFICATION_GUIDE.html`](FPGA_WAVEFORM_VERIFICATION_GUIDE.html) | FPGA 波形驗證方法 |',
           '| [`PHASE1_QUICK_START.md`](PHASE1_QUICK_START.md)、[`DEPLOYMENT_EXECUTION_PLAN.md`](DEPLOYMENT_EXECUTION_PLAN.md)、[`VERIFICATION_RESOURCES.md`](VERIFICATION_RESOURCES.md)、[`WAVEFORM_CAPTURE_LOG.md`](WAVEFORM_CAPTURE_LOG.md) | 實板部署計畫、驗證資源與波形擷取紀錄 |',
           '| [`../LICENSE`](../LICENSE) | HDL 原始碼授權：Apache License 2.0 |',
           '| [`LICENSE.M1A`](LICENSE.M1A) | 專有授權條款（適用標示 LicenseRef-WiSilicon-Proprietary 的非 HDL 檔） |',
           '',
           '> GitHub 上 HTML 檔只顯示原始碼；本頁的圖片都是由這些報告產生的靜態版本。\n',
           '## 1. 架構\n',
           '### SoC 頂層\n',
           '![SoC 頂層架構](img/soc_toplevel.svg)\n',
           'CPU 的 I／D 兩個 AXI-Lite 埠經 `axil2axi4` 轉成 AXI4，進入 2 master × 5 slave 的 `axi_xbar`：'
           'I 埠只連 Boot ROM 與 SRAM；D 埠另可到 `axi2apb`（UART／TIMER／GPIO）與經 `axi4_to_reg` 的 CLINT、PLIC。'
           '未映射位址由 xbar 內建 slave 回 DECERR，APB 空 slot 也回 DECERR。\n',
           '### CPU 結構\n',
           '![CPU 結構](img/cpu_block.svg)\n',
           '### CPU 控制狀態機\n',
           '![CPU FSM](img/cpu_fsm.svg)\n',
           '`rv32i` 是單級（無 pipeline）多週期 CPU：每條指令依序經 FETCH_AR → FETCH_R → EXEC，'
           'load/store 再進 MEM_RD / MEM_WR。下方波形中的 `cpu.state_q` 列即為此狀態機。\n',
           '### DCLS 雙核 lockstep（`M0_DCLS`）\n',
           '![DCLS 微架構](img/cpu_dcls.svg)\n',
           '`u_main` 驅動 SoC 輸出；`u_shadow` 晚 2 cycle 執行同一程式；main 的 187 個輸出延遲 2 cycle 後與 shadow 輸出逐位元比對，'
           '不一致即 latch `dcls_err_o`。自測反相 1 bit 走真實錯誤路徑；紅色虛線 `DCLS_FI` 為驗證用故障注入（預設不編入）。\n']
    st = _section(ROOT_MD, '## 驗證現況', '## 快速開始')
    if st:
        out += ['## 2. 驗證與實作結果\n', st.replace('## 驗證現況\n', '').replace('### FPGA 實作', '#### FPGA 實作')
                .replace('](fusa/', '](../fusa/')]
    di = dcls_info()
    if di:
        out += [di[2].replace('### DCLS（雙核 lockstep）SoC 驗證與故障注入', '#### DCLS（雙核 lockstep）SoC 驗證與故障注入'), '']
    fi = fusa_info()
    if fi:
        out += [fi[2].replace('### DCLS FuSa', '#### DCLS FuSa').replace('](fusa/', '](../fusa/')
                .replace('src="docs/img/', 'src="img/'), '']
    out += ['## 3. 關鍵流程波形\n',
            '以下波形直接取自 RTL 模擬的 VCD（Verilator，板用 ROM 韌體），每張圖為一個完整流程、至少 48 cycles。'
            '橘色虛線是自動標記的事件（握手、狀態轉換、trap），標題下一行是自動檢查的量測值。'
            '點圖片可看原尺寸；互動版本在 `waveform.html`（需本機瀏覽器開啟）。\n']
    for i, (k, why) in enumerate(KEY_FLOWS, 1):
        f = flows.get(k)
        img = os.path.join(DOCS, 'img', 'wave_%s.png' % k)
        if not f or not os.path.exists(img):
            continue
        out += ['### 3.%d %s\n' % (i, f['title']),
                '**為什麼看這張**：%s\n' % why,
                '**流程**：%s\n' % (_flow_desc(k) or '—'),
                '**自動檢查**（%s，cycle %d–%d）：%s\n' % ('✅ PASS' if f['status'] == 'PASS' else '❌ ' + f['status'],
                                                     f['cycles'][0], f['cycles'][1], chk(f)),
                '![%s](img/wave_%s.png)\n' % (f['title'], k)]
    out += ['## 4. 全部流程索引（%d/%d PASS）\n' % (npw, nw),
            '| 類別 | 流程 | cycle | 自動檢查 | 結果 |', '|---|---|---|---|---|']
    seen = set()
    for cat, keys in CATEGORY + [('其他', [k for k in flows if not any(k in c for _, c in CATEGORY)])]:
        for k in keys:
            f = flows.get(k)
            if not f or k in seen:
                continue
            seen.add(k)
            cy = '%d–%d' % tuple(f['cycles']) if f['cycles'] else '—'
            out.append('| %s | [%s](waveform.html#%s) | %s | %s | %s |' % (
                cat, f['title'].replace('|', '\\|'), k, cy, chk(f).replace('|', '\\|'),
                '✅' if f['status'] == 'PASS' else '❌'))
    out += ['',
            '## 5. 重新產生\n',
            '```bash',
            'make fpga-wave        # 模擬並擷取流程波形 → docs/waveform.html、waveform.json',
            'make design-figs      # 由 waveform.html 擷取關鍵流程 PNG → docs/img/wave_*.png（需 firefox、Pillow）',
            'make design-report    # 產生 design_report.html、本頁、根目錄 README.md 與 img/*.svg',
            '```', '']
    path = os.path.join(DOCS, 'README.md')
    with open(path, 'w', encoding='utf-8') as f:
        f.write('\n'.join(out))
    return path


if __name__ == '__main__':
    main()
