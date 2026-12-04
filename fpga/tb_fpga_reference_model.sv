// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 WiSilicon. All rights reserved.
`timescale 1ns/1ps
// Portable smoke for the driver, M0 ROM and serial wiring. XSim covers vendor IP.
module tb_fpga_reference_model;
  logic clk = 0, reset_n = 0;
  wire ja_uart_tx, pass_led, fail_led;
  wire [3:0] led;
  m0_pynq_z2_reference_top dut (.sysclk(clk), .reset_button(!reset_n), .*);
  always #10 clk = ~clk;
  initial begin
    repeat (5) @(negedge clk);
    reset_n = 1;
    wait (pass_led || fail_led);
    if (fail_led) $fatal(1, "reference model: failed at step %0d", led);
    $display("PASS FPGA reference model: AXI/APB mailbox, M0 I2C slave ACK/data and UART round trip");
    $finish;
  end
  initial begin
    #2_000_000;
    $fatal(1, "reference model timeout step=%0d pc=%h", led, dut.soc.cpu.pc_q);
  end
endmodule

module m0_pynq_z2_clock(input wire sysclk, output wire clk, locked);
  assign clk = sysclk;
  assign locked = 1'b1;
endmodule

module m0_reference_ip_wrapper (
  input logic clk, reset_n,
  input logic [31:0] S_AXI_awaddr, S_AXI_wdata, S_AXI_araddr,
  input logic [2:0] S_AXI_awprot, S_AXI_arprot,
  input logic [3:0] S_AXI_wstrb,
  input logic S_AXI_awvalid, S_AXI_wvalid, S_AXI_bready, S_AXI_arvalid, S_AXI_rready,
  output wire S_AXI_awready, S_AXI_wready, S_AXI_arready,
  output logic S_AXI_bvalid, S_AXI_rvalid,
  output logic [1:0] S_AXI_bresp, S_AXI_rresp,
  output logic [31:0] S_AXI_rdata,
  output logic [31:0] M_APB_paddr, M_APB_pwdata,
  output logic [3:0] M_APB_pstrb,
  output wire M_APB_psel, M_APB_penable,
  output logic M_APB_pwrite,
  input logic [31:0] M_APB_prdata,
  input logic M_APB_pready, M_APB_pslverr, scl_i, sda_i, uart_rx,
  output wire scl_o, sda_o,
  output logic scl_t = 1, sda_t = 1, uart_tx = 1
);
  localparam logic [31:0] UART = 32'h40000000, IIC = 32'h40010000, APB = 32'h40020000;
  localparam int BIT_CYCLES = 432, I2C_HALF = 250;
  typedef enum logic [1:0] {IDLE, SETUP, ACCESS} phase_t;
  phase_t phase;
  logic have_aw, have_w;
  logic [31:0] awaddr, wdata;
  logic [3:0] wstrb;
  logic start_iic = 0, start_uart = 0, iic_address_seen = 0, iic_enabled = 0;
  logic rx_valid = 0;
  logic [7:0] rx_data;
  assign scl_o = 0;
  assign sda_o = 0;
  assign M_APB_psel = phase != IDLE;
  assign M_APB_penable = phase == ACCESS;
  assign S_AXI_awready = !have_aw && phase == IDLE && !S_AXI_bvalid;
  assign S_AXI_wready = !have_w && phase == IDLE && !S_AXI_bvalid;
  assign S_AXI_arready = phase == IDLE && !S_AXI_rvalid;

  always @(posedge clk) begin
    if (!reset_n) begin
      phase <= IDLE;
      have_aw <= 0;
      have_w <= 0;
      S_AXI_bvalid <= 0;
      S_AXI_rvalid <= 0;
    end else begin
      if (S_AXI_bready) S_AXI_bvalid <= 0;
      if (S_AXI_rready) S_AXI_rvalid <= 0;
      if (S_AXI_awvalid && S_AXI_awready) begin
        awaddr <= S_AXI_awaddr;
        have_aw <= 1;
      end
      if (S_AXI_wvalid && S_AXI_wready) begin
        wdata <= S_AXI_wdata;
        wstrb <= S_AXI_wstrb;
        have_w <= 1;
      end
      case (phase)
        IDLE: if (have_aw && have_w) begin
          have_aw <= 0;
          have_w <= 0;
          if (awaddr >= APB && awaddr < APB + 4096) begin
            M_APB_paddr <= awaddr;
            M_APB_pwdata <= wdata;
            M_APB_pstrb <= wstrb;
            M_APB_pwrite <= 1;
            phase <= SETUP;
          end else begin
            S_AXI_bvalid <= 1;
            S_AXI_bresp <= 0;
            case (awaddr)
              IIC + 'h40: if (wdata != 'ha) $fatal(1, "IIC reset value");
              IIC + 'h100: iic_enabled <= wdata == 1;
              IIC + 'h108: begin
                if (!iic_enabled) $fatal(1, "IIC was not enabled");
                if (wdata == 'h1a4) iic_address_seen <= 1;
                else if (wdata == 'h2a6 && iic_address_seen) start_iic <= 1;
                else $fatal(1, "IIC command %h", wdata);
              end
              UART + 4: begin
                if (wdata != 'h96) $fatal(1, "UART TX value");
                start_uart <= 1;
              end
              default: S_AXI_bresp <= 3;
            endcase
          end
        end else if (S_AXI_arvalid && S_AXI_arready) begin
          if (S_AXI_araddr >= APB && S_AXI_araddr < APB + 4096) begin
            M_APB_paddr <= S_AXI_araddr;
            M_APB_pstrb <= 0;
            M_APB_pwrite <= 0;
            phase <= SETUP;
          end else begin
            S_AXI_rvalid <= 1;
            S_AXI_rresp <= 0;
            case (S_AXI_araddr)
              UART + 8: S_AXI_rdata <= {31'b0, rx_valid};
              UART: S_AXI_rdata <= {24'b0, rx_data};
              IIC + 'h20: S_AXI_rdata <= 0;
              default: S_AXI_rresp <= 3;
            endcase
          end
        end
        SETUP: phase <= ACCESS;
        ACCESS: if (M_APB_pready) begin
          phase <= IDLE;
          if (M_APB_pwrite) begin
            S_AXI_bvalid <= 1;
            S_AXI_bresp <= M_APB_pslverr ? 2 : 0;
          end else begin
            S_AXI_rvalid <= 1;
            S_AXI_rresp <= M_APB_pslverr ? 2 : 0;
            S_AXI_rdata <= M_APB_prdata;
          end
        end
        default: $fatal(1, "invalid APB phase");
      endcase
    end
  end

  task automatic i2c_byte(input logic [7:0] value);
    for (int i = 7; i >= 0; i--) begin
      sda_t = value[i];
      repeat (I2C_HALF) @(negedge clk);
      scl_t = 1;
      wait (scl_i);
      repeat (I2C_HALF) @(negedge clk);
      scl_t = 0;
    end
    sda_t = 1;
    repeat (I2C_HALF) @(negedge clk);
    scl_t = 1;
    wait (scl_i);
    repeat (I2C_HALF) @(negedge clk);
    if (sda_i !== 0) $fatal(1, "M0 I2C did not ACK %h", value);
    scl_t = 0;
  endtask

  initial begin
    wait (start_iic);
    @(negedge clk);
    sda_t = 0;
    repeat (I2C_HALF) @(negedge clk);
    scl_t = 0;
    i2c_byte(8'ha4);
    i2c_byte(8'ha6);
    sda_t = 0;
    repeat (I2C_HALF) @(negedge clk);
    scl_t = 1;
    wait (scl_i);
    repeat (I2C_HALF) @(negedge clk);
    sda_t = 1;
  end

  initial begin
    logic [7:0] value = 8'h96;
    wait (start_uart);
    @(negedge clk);
    uart_tx = 0;
    repeat (BIT_CYCLES) @(negedge clk);
    for (int i = 0; i < 8; i++) begin
      uart_tx = value[i];
      repeat (BIT_CYCLES) @(negedge clk);
    end
    uart_tx = 1;
    @(negedge uart_rx);
    repeat (BIT_CYCLES + BIT_CYCLES / 2) @(negedge clk);
    for (int i = 0; i < 8; i++) begin
      rx_data[i] = uart_rx;
      repeat (BIT_CYCLES) @(negedge clk);
    end
    if (uart_rx !== 1) $fatal(1, "M0 UART stop bit");
    rx_valid = 1;
  end
endmodule
