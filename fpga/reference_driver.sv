// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
// Self-contained AXI4-Lite master for the Xilinx reference IP in PL.
module m0_reference_driver (
  input logic clk, reset_n,
  output logic pass, fail,
  output logic [3:0] step,
  output logic [31:0] awaddr, wdata, araddr,
  output logic [3:0] wstrb,
  output logic awvalid, wvalid, bready, arvalid, rready,
  input logic awready, wready, bvalid, arready, rvalid,
  input logic [1:0] bresp, rresp,
  input logic [31:0] rdata
);
  localparam logic [31:0] UART = 32'h40000000, IIC = 32'h40010000, APB = 32'h40020000;
  typedef enum logic [1:0] {ISSUE, REQUEST, RESPONSE, STOP} state_t;
  state_t state;
  logic [22:0] watchdog;
  logic write_op, poll_op;
  logic [31:0] address, value, mask;
  logic [3:0] strobe;

  always_comb begin
    address = 0;
    value = 0;
    mask = '1;
    strobe = '1;
    write_op = 1;
    poll_op = 0;
    case (step)
      0: begin address = APB + 4; value = 32'hc0010001; write_op = 0; poll_op = 1; end
      1: begin address = APB; value = 32'haa55cc33; end
      2: begin address = APB; value = 32'h00110022; strobe = 4'b0101; end
      3: begin address = APB; value = 32'haa11cc22; write_op = 0; end
      4: begin address = IIC + 'h40; value = 'ha; end  // software reset
      5: begin address = IIC + 'h100; value = 1; end  // enable
      6: begin address = IIC + 'h108; value = 'h1a4; end // START, address 0x52, write
      7: begin address = IIC + 'h108; value = 'h2a6; end // data 0xa6, STOP
      8: begin address = UART + 4; value = 'h96; end
      9: begin address = UART + 8; value = 1; mask = 1; write_op = 0; poll_op = 1; end
      10: begin address = UART; value = 'h69; mask = 'hff; write_op = 0; end
      11: begin address = APB + 4; value = 32'hc0010002; write_op = 0; poll_op = 1; end
      12: begin address = IIC + 'h20; value = 0; mask = 2; write_op = 0; end // TX error
      default: write_op = 0;
    endcase
  end

  assign awaddr = address;
  assign araddr = address;
  assign wdata = value;
  assign wstrb = strobe;
  assign bready = state == RESPONSE && write_op;
  assign rready = state == RESPONSE && !write_op;

  always_ff @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      state <= ISSUE;
      step <= 0;
      watchdog <= 0;
      awvalid <= 0;
      wvalid <= 0;
      arvalid <= 0;
      pass <= 0;
      fail <= 0;
    end else if (state != STOP) begin
      watchdog <= watchdog + 1'b1;
      if (&watchdog) begin
        fail <= 1;
        state <= STOP;
        awvalid <= 0;
        wvalid <= 0;
        arvalid <= 0;
      end else case (state)
        ISSUE: begin
          awvalid <= write_op;
          wvalid <= write_op;
          arvalid <= !write_op;
          state <= REQUEST;
        end
        REQUEST: begin
          if (awready) awvalid <= 0;
          if (wready) wvalid <= 0;
          if (arready) arvalid <= 0;
          if ((!awvalid || awready) && (!wvalid || wready) && (!arvalid || arready))
            state <= RESPONSE;
        end
        RESPONSE: begin
          if ((bvalid && bready) || (rvalid && rready)) begin
            if ((write_op && bresp != 0) || (!write_op && (rresp != 0 ||
                (!poll_op && ((rdata & mask) != value)) ||
                (address == APB + 4 && rdata == 32'hc00100ff)))) begin
              fail <= 1;
              state <= STOP;
            end else if (step == 12) begin
              pass <= 1;
              state <= STOP;
            end else begin
              if (write_op || (rdata & mask) == value) step <= step + 1'b1;
              state <= ISSUE;
            end
          end
        end
        default: state <= STOP;
      endcase
    end
endmodule
