// rv_debug_dtm.v -- RV32 系列的除錯子系統 wrapper（本 repo 自有）。
// 例化 Magpie_M1A fd07abf 的 dtm.v（內含 dm.v），AUTH=0，認證與 DMI 計數埠在此 tie-off。
// dm.v / dtm.v 原檔不改（見 MANIFEST.json）。
//   * rst：DM/DTM 的同步高態 reset（power-on，不受 ndmreset 影響）。
//   * sys_rst_n：hart 端 reset 狀態（1 = hart 未在 reset 中），通常接核心的 rst_n。
//   * JTAG tck/tms/tdi 在 dtm 內以 clk 同步取樣：clk 頻率需 >= 8 倍 TCK。
//   * SBA 為 AXI-Lite 主端（32 位元，byte/half/word）。
`default_nettype none
module rv_debug_dtm (
    input  wire        clk,
    input  wire        rst,
    input  wire        sys_rst_n,
    input  wire        tck,
    input  wire        tms,
    input  wire        tdi,
    output wire        tdo,
    output wire        halt_req,
    output wire        resume_req,
    output wire        ndmreset,
    input  wire        hart_halted,
    input  wire        hart_havereset,
    output wire        acc_en,
    output wire        acc_write,
    output wire [15:0] acc_regno,
    output wire [31:0] acc_wdata,
    input  wire [31:0] acc_rdata,
    input  wire        acc_err,
    output wire [31:0] sba_awaddr, output wire sba_awvalid, input wire sba_awready,
    output wire [31:0] sba_wdata, output wire [3:0] sba_wstrb,
    output wire sba_wvalid, input wire sba_wready,
    input  wire [1:0] sba_bresp, input wire sba_bvalid, output wire sba_bready,
    output wire [31:0] sba_araddr, output wire sba_arvalid, input wire sba_arready,
    input  wire [31:0] sba_rdata, input wire [1:0] sba_rresp,
    input  wire sba_rvalid, output wire sba_rready,
    output wire        sba_busy
);
    /* verilator lint_off UNUSEDSIGNAL */
    wire [63:0] dmi_reads_unused, dmi_writes_unused;
    wire        authdata_we_unused;
    wire [31:0] authdata_wdata_unused;
    /* verilator lint_on UNUSEDSIGNAL */
    dtm #(.AUTH(0)) u_dtm (
        .clk(clk), .rst(rst), .sys_rst_n(sys_rst_n),
        .tck(tck), .tms(tms), .tdi(tdi), .tdo(tdo),
        .halt_req(halt_req), .resume_req(resume_req), .ndmreset(ndmreset),
        .hart_halted(hart_halted), .hart_havereset(hart_havereset),
        .acc_en(acc_en), .acc_write(acc_write), .acc_regno(acc_regno),
        .acc_wdata(acc_wdata), .acc_rdata(acc_rdata), .acc_err(acc_err),
        .sba_awaddr(sba_awaddr), .sba_awvalid(sba_awvalid), .sba_awready(sba_awready),
        .sba_wdata(sba_wdata), .sba_wstrb(sba_wstrb), .sba_wvalid(sba_wvalid), .sba_wready(sba_wready),
        .sba_bresp(sba_bresp), .sba_bvalid(sba_bvalid), .sba_bready(sba_bready),
        .sba_araddr(sba_araddr), .sba_arvalid(sba_arvalid), .sba_arready(sba_arready),
        .sba_rdata(sba_rdata), .sba_rresp(sba_rresp), .sba_rvalid(sba_rvalid), .sba_rready(sba_rready),
        .sba_busy(sba_busy),
        .dmi_reads(dmi_reads_unused), .dmi_writes(dmi_writes_unused),
        .auth_ok_i(1'b1), .authbusy_i(1'b0), .sba_en_i(1'b1),
        .authdata_we_o(authdata_we_unused), .authdata_wdata_o(authdata_wdata_unused),
        .authdata_rdata_i(32'd0)
    );
endmodule
`default_nettype wire
