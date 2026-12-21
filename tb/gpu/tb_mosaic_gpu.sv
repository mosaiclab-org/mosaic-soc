// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// Runs one kernel image on mosaic_gpu against a 64 KiB memory that grants and
// answers after random delays, and compares the memory with expect.hex.
//   +image=<hex> +in=<hex> +expect=<hex>  +words=<n>   a kernel that must pass
//   +image=<hex> +cause=<n>                            one that must fault
//   +image=<hex> +stop=1                               one the host must stop
//   +stall=<0..7>  how often the memory makes the core wait (0: never)

module tb_mosaic_gpu;
  parameter int unsigned Warps = 2;
  parameter int unsigned Lanes = 2;

  logic clk = 1'b0, rst_n = 1'b0, irq;
  always #5 clk = ~clk;

  obi_pkg::obi_req_t  sreq, mreq;
  obi_pkg::obi_resp_t sresp, mresp;

  mosaic_gpu #(.Warps(Warps), .Lanes(Lanes)) dut (
      .clk_i(clk), .rst_ni(rst_n), .slave_req_i(sreq), .slave_resp_o(sresp),
      .master_req_o(mreq), .master_resp_i(mresp), .irq_o(irq));

  // ---- memory ------------------------------------------------------------
  logic [31:0] mem[16384], expected[8192];
  int unsigned stall = 0, delay;
  logic pending, grant_ok;
  obi_pkg::obi_req_t held;
  assign mresp.gnt = mreq.req && grant_ok && !pending;

  always @(posedge clk) begin
    grant_ok     <= ($urandom & 7) >= stall;
    mresp.rvalid <= 1'b0;
    if (!rst_n) begin
      pending <= 1'b0;
    end else if (mresp.gnt) begin
      if (mreq.addr >= 32'h1_0000) $fatal(1, "TB FAIL: address %h", mreq.addr);
      for (int b = 0; b < 4; b++)
        if (mreq.we && mreq.be[b]) mem[mreq.addr[15:2]][8*b+:8] <= mreq.wdata[8*b+:8];
      if (stall == 0) begin
        mresp.rvalid <= 1'b1;
        mresp.rdata  <= mreq.we ? $urandom : mem[mreq.addr[15:2]];
      end else begin
        pending <= 1'b1;
        held    <= mreq;
        delay   <= $urandom_range(3);
      end
    end else if (pending) begin
      delay <= delay - 1;
      if (delay == 0) begin
        pending      <= 1'b0;
        mresp.rvalid <= 1'b1;
        mresp.rdata  <= held.we ? $urandom : mem[held.addr[15:2]];
      end
    end
  end

  // The request must hold until it is granted.
  obi_pkg::obi_req_t last_req;
  logic last_wait;
  always @(posedge clk) begin
    last_req  <= mreq;
    last_wait <= rst_n && mreq.req && !mresp.gnt;
    if (rst_n && last_wait && mreq != last_req) $fatal(1, "TB FAIL: a request changed");
  end

  // ---- host --------------------------------------------------------------
  task automatic bus(input logic we, input logic [31:0] addr, inout logic [31:0] data);
    @(negedge clk);
    sreq = '{req: 1'b1, we: we, be: 4'hf, addr: addr, wdata: data};
    @(negedge clk);
    sreq = '0;
    if (!sresp.rvalid) $fatal(1, "TB FAIL: no answer from the register port");
    if (!we) data = sresp.rdata;
  endtask
  task automatic put(input logic [31:0] addr, input logic [31:0] data);
    logic [31:0] d = data;
    bus(1'b1, addr, d);
  endtask
  task automatic get(input logic [31:0] addr, output logic [31:0] data);
    data = '0;
    bus(1'b0, addr, data);
  endtask

  string file;
  int unsigned words = 0, cause = 0, stop = 0, bad = 0;
  logic [31:0] status, cycles, instrs, lanes, r;

  initial begin
    sreq = '0;
    foreach (mem[i]) mem[i] = 32'hdead_beef;
    void'($value$plusargs("stall=%d", stall));
    void'($value$plusargs("words=%d", words));
    void'($value$plusargs("cause=%d", cause));
    void'($value$plusargs("stop=%d", stop));
    if (!$value$plusargs("image=%s", file)) $fatal(1, "TB FAIL: no +image");
    $readmemh(file, mem);
    if ($value$plusargs("in=%s", file)) $readmemh(file, mem, 'h2000);
    if ($value$plusargs("expect=%s", file)) $readmemh(file, expected, 0, words - 1);
    repeat (4) @(posedge clk);
    rst_n = 1'b1;

    get(32'h1c, r);
    if (r != {16'b0, 8'(Lanes), 8'(Warps)}) $fatal(1, "TB FAIL: CONFIG %h", r);
    put(32'h08, 32'h0);
    put(32'h0c, 32'h8000);
    // Twice: a second start must give the same result from a used core.
    for (int run = 0; run < 2; run++) begin
      put(32'h00, 32'h1);
      get(32'h04, status);
      if (stop != 0) begin
        repeat (500) @(posedge clk);
        if (irq) $fatal(1, "TB FAIL: the endless kernel ended");
        put(32'h00, 32'h2);
      end
      fork : wait_irq
        wait (irq);
        begin
          repeat (2_000_000) @(posedge clk);
          $fatal(1, "TB FAIL: no interrupt");
        end
      join_any
      disable wait_irq;
      get(32'h04, status);
      if (status[0] || status[2] != (cause != 0) || status[1] != (cause == 0) ||
          status[7:4] != 4'(cause)) begin
        get(32'h20, r);
        $fatal(1, "TB FAIL: STATUS %h, wanted cause %0d, at pc %h", status, cause, r);
      end
      get(32'h10, cycles);
      get(32'h14, instrs);
      get(32'h18, lanes);
      put(32'h04, 32'h6);
      @(negedge clk);
      if (irq) $fatal(1, "TB FAIL: the interrupt did not clear");
      if (words == 0 && mem['h3000] != 32'hdead_beef) $fatal(1, "TB FAIL: ran past the fault");
    end
    for (int i = 0; i < words; i++) begin
      if (mem['h3000 + i] !== expected[i]) begin
        bad++;
        if (bad <= 5) $display("word %0d: %h, expected %h", i, mem['h3000 + i], expected[i]);
      end
    end
    if (bad != 0) $fatal(1, "TB FAIL: %0d of %0d words differ", bad, words);
    $display("RUN PASS cycles=%0d instrs=%0d lanes=%0d", cycles, instrs, lanes);
    $finish;
  end
endmodule
