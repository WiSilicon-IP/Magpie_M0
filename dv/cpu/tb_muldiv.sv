// SPDX-License-Identifier: Apache-2.0
// Compare each implementation with independent 64-bit arithmetic.
module tb_muldiv;
  bit clk, rst_n, req;
  logic [31:0] a, b;
  logic [2:0] op;
  wire [2:0] done;
  wire [31:0] result [3];
  bit [2:0] seen;
  for (genvar g = 0; g < 3; g++) begin : variants
    rv32i_muldiv #(.MUL_CYCLES(1 << g), .DIV_EARLY(g == 2 ? 0 : 1)) dut (
      .clk, .rst_n, .req_i(req && !seen[g]), .op_i(op), .a_i(a), .b_i(b),
      .done_o(done[g]), .busy_o(), .result_o(result[g]));
  end
  always #5 clk = !clk;

  task automatic check(input logic [31:0] x, y, input logic [2:0] func);
    longint signed sx, sy, product;
    logic [31:0] expected;
    int cycles;
    bit [2:0] completed;
    sx = {{32{x[31]}}, x};
    sy = {{32{y[31]}}, y};
    product = ((func == 3) ? $signed({32'b0,x}) : sx) *
              ((func >= 2) ? $signed({32'b0,y}) : sy);
    case (func)
      0: expected = product[31:0];
      1,2,3: expected = product[63:32];
      4: expected = y == 0 ? '1 : 32'(sx / sy);
      5: expected = y == 0 ? '1 : x / y;
      6: expected = y == 0 ? x : 32'(sx % sy);
      default: expected = y == 0 ? x : x % y;
    endcase
    a = x;
    b = y;
    op = func;
    req = 1;
    seen = 0;
    cycles = 0;
    while (seen != 7) begin
      @(posedge clk);
      cycles++;
      if (cycles > 34) $fatal(1, "timeout");
      for (int j = 0; j < 3; j++) begin
        if (done[j]) begin
          if (result[j] !== expected)
            $fatal(1, "variant %d op %d a=%h b=%h got=%h expected=%h",j,func,x,y,result[j],expected);
          if (func < 4 && cycles != (1 << j)) $fatal(1, "MUL latency");
          if (func >= 4 && j == 2 && cycles != 34) $fatal(1, "DIV latency");
          if (func >= 4 && j != 2 && (y == 0 || y == 1 || y == 8) && cycles != 1)
            $fatal(1, "DIV shortcut");
        end
      end
      completed = done;
      #1;
      // Sample the completion vector captured at the clock edge.
      seen |= completed;
      @(negedge clk);
    end
  endtask
  logic [31:0] edges [9] = '{0,1,2,8,32'hffffffff,32'h80000000,32'h7fffffff,32'hfffffffc,3};
  initial begin
    repeat (2) @(negedge clk);
    rst_n = 1;
    for (int f = 0; f < 8; f++) begin
      foreach (edges[i]) foreach (edges[j]) check(edges[i],edges[j],f[2:0]);
      repeat (1000) check($urandom, $urandom, f[2:0]);
    end
    $display("PASS 8648 arithmetic vectors per variant (1/2/4-cycle MUL, fast/fixed DIV)");
    $finish;
  end
endmodule
