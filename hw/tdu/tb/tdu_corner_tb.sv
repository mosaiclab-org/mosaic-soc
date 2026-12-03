// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// tdu_corner_tb.sv — corner cases of the Task Dispatch Unit, and a randomized
// run against a reference queue.
//
// Table IV of the MCSoC 2026 paper cites this testbench. The file the paper
// was checked with was lost before it was committed; this one was rewritten
// on 2026-12-03 to cover the same list, and it reports its own check count.
//
//   A  overflow: a push to a full queue is a bus error, enqueues nothing,
//      wakes nobody and raises no interrupt
//   B  empty pop: returns 0 without an error, and the pointers stay consistent
//   C  hints: a masked, awake or out-of-range target is not woken; a valid one
//      is woken for exactly one cycle, the cycle after the push
//   D  priority never reorders the queue, including across pointer wrap
//   E  back-to-back pops in consecutive cycles get different tasks, in order
//   F  partial writes (wstrb != 4'hF) are errors and change nothing
//   G  20,000 random operations against a reference queue, with a monitor
//      that checks core_wake in every cycle of the whole run
//
// Every bus operation takes one cycle: the request is driven at the falling
// edge, the response is sampled 1 ns later, and the rising edge commits it.

`timescale 1ns/1ps

module tdu_corner_tb;

  import tdu_pkg::*;

  localparam int unsigned NUM_HARTS  = 7;
  localparam int unsigned DEPTH      = TASK_QUEUE_DEPTH;
  localparam int unsigned RANDOM_OPS = 20000;
  localparam time         CLK_PERIOD = 10ns;

  localparam logic [31:0] WAKE_MASK = TDU_WAKE_MASK_OFFSET;
  localparam logic [31:0] WAKE_REQ  = TDU_WAKE_REQ_OFFSET;
  localparam logic [31:0] PUSH      = TDU_TASK_PUSH_OFFSET;
  localparam logic [31:0] POP       = TDU_TASK_POP_OFFSET;
  localparam logic [31:0] STATUS    = TDU_TASK_STATUS_OFFSET;

  logic clk, rst_n;
  reg_pkg::reg_req_t req;
  reg_pkg::reg_rsp_t rsp;
  logic [NUM_HARTS-1:0] core_running, core_sleep, core_wake, core_park;
  logic                 tdu_irq;

  tdu #(.NUM_HARTS(NUM_HARTS)) dut (
      .clk_i          (clk),
      .rst_ni         (rst_n),
      .reg_req_i      (req),
      .reg_rsp_o      (rsp),
      .core_running_i (core_running),
      .core_sleep_i   (core_sleep),
      .core_wake_o    (core_wake),
      .core_park_o    (core_park),
      .tdu_irq_o      (tdu_irq)
  );

  initial clk = 1'b0;
  always #(CLK_PERIOD/2) clk = ~clk;

  // ── Reference model ────────────────────────────────────────────
  logic [31:0]          model_q[$];
  logic [NUM_HARTS-1:0] model_mask;
  int unsigned          accepted_pushes;

  // Set by op() for the coming rising edge, consumed by the monitor.
  logic [NUM_HARTS-1:0] exp_wake;
  bit                   exp_from_req;
  logic [NUM_HARTS-1:0] next_sleep;   // core_sleep applied at the next op
  logic [NUM_HARTS-1:0] last_wake;    // core_wake seen during the last op
  logic                 last_irq;

  int unsigned checks, fails;

  task automatic check(input bit ok, input string msg);
    checks++;
    if (ok) $display("[PASS] %s", msg);
    else begin
      fails++;
      $display("[FAIL] %s", msg);
    end
  endtask

  function automatic logic [31:0] desc(input logic [15:0] id, input int hint, input int prio);
    return {id, 5'(hint), 3'(prio), 8'h00};
  endfunction

  function automatic logic [31:0] status_of(input int unsigned n);
    return {26'h0, n == DEPTH, n == 0, 4'(n)};
  endfunction

  // One bus operation. Returns what the DUT answered and what the reference
  // model expects, and updates the model.
  task automatic op(input bit wr, input logic [31:0] addr, input logic [31:0] wdata,
                    input logic [3:0] wstrb,
                    output logic [31:0] rdata, output bit err,
                    output logic [31:0] exp_rdata, output bit exp_err);
    logic [NUM_HARTS-1:0] w;
    @(negedge clk);
    core_sleep = next_sleep;
    req.valid = 1'b1;
    req.write = wr;
    req.addr  = addr;
    req.wdata = wdata;
    req.wstrb = wstrb;
    #1;
    rdata     = rsp.rdata;
    err       = rsp.error;
    last_wake = core_wake;
    last_irq  = tdu_irq;
    exp_rdata = '0;
    exp_err   = 1'b0;
    w         = '0;
    if (wr && wstrb != 4'hF) begin
      exp_err = 1'b1;
    end else if (wr) begin
      if (addr == WAKE_MASK) model_mask = wdata[NUM_HARTS-1:0];
      else if (addr == WAKE_REQ) w = wdata[NUM_HARTS-1:0];
      else if (addr == PUSH) begin
        if (model_q.size() == DEPTH) exp_err = 1'b1;
        else begin
          model_q.push_back(wdata);
          accepted_pushes++;
          if (int'(wdata[15:11]) < NUM_HARTS)
            w = model_mask & core_sleep & (NUM_HARTS'(1) << wdata[15:11]);
        end
      end
    end else begin
      if (addr == WAKE_MASK) exp_rdata = 32'(model_mask);
      else if (addr == POP && model_q.size() != 0) exp_rdata = model_q.pop_front();
      else if (addr == STATUS) exp_rdata = status_of(model_q.size());
    end
    exp_wake     = w;
    exp_from_req = wr && wstrb == 4'hF && addr == WAKE_REQ;
  endtask

  task automatic idle();
    @(negedge clk);
    core_sleep = next_sleep;
    req.valid  = 1'b0;
    req.write  = 1'b0;
    req.wstrb  = 4'h0;
    #1;
    last_wake    = core_wake;
    last_irq     = tdu_irq;
    exp_wake     = '0;
    exp_from_req = 1'b0;
  endtask

  // Shorthands for the directed sections.
  logic [31:0] rd, xr;
  bit          er, xe;
  task automatic wr32(input logic [31:0] a, input logic [31:0] d);
    op(1'b1, a, d, 4'hF, rd, er, xr, xe);
  endtask
  task automatic rd32(input logic [31:0] a);
    op(1'b0, a, 32'h0, 4'hF, rd, er, xr, xe);
  endtask

  // ── Per-cycle wake monitor ─────────────────────────────────────
  // 3 ns after every rising edge, core_wake must equal what the model
  // predicted for that edge, and be zero on every other cycle.
  int unsigned wake_mismatches, task_wake_bits, irq_pulses;

  always @(posedge clk) begin
    #3;
    if (rst_n) begin
      if (core_wake !== exp_wake) begin
        wake_mismatches++;
        if (wake_mismatches <= 5)
          $display("[MON] %0t core_wake %b, expected %b", $time, core_wake, exp_wake);
      end
      if (!exp_from_req) task_wake_bits += $countones(core_wake);
      if (tdu_irq) irq_pulses++;
      exp_wake     = '0;
      exp_from_req = 1'b0;
    end
  end

  // ── xorshift32: the same sequence in every simulator ───────────
  logic [31:0] rng_state = 32'h2026_0C5C;
  function automatic logic [31:0] rnd();
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
  endfunction

  // ── Stimulus ───────────────────────────────────────────────────
  logic [31:0] pushed[$], popped[$];
  logic [31:0] r1, r2, r;
  int unsigned mismatches, full_hits, empty_hits, sel;
  bit          ok;

  initial begin
    req          = '0;
    core_running = '0;
    core_sleep   = '0;
    next_sleep   = '0;
    model_mask   = '0;
    exp_wake     = '0;
    exp_from_req = 1'b0;
    rst_n        = 1'b0;
    repeat (4) @(posedge clk);
    @(negedge clk);
    rst_n = 1'b1;

    next_sleep = 7'b111_1110;          // every worker asleep
    wr32(WAKE_MASK, 32'h7E);           // workers 1..6 may be woken

    // ── A. Overflow ──
    pushed.delete();
    for (int i = 0; i < DEPTH; i++) begin
      pushed.push_back(desc(16'hA000 + 16'(i), 1 + i % 6, i % 8));
      wr32(PUSH, pushed[i]);
    end
    rd32(STATUS);
    check(rd == 32'h28, "A1 eight pushes fill the queue (TASK_STATUS 0x28)");
    wr32(PUSH, desc(16'hA0FF, 2, 0));  // core 2 is masked in and asleep
    check(er == 1'b1, "A2 a push to a full queue is a bus error");
    rd32(STATUS);
    check(last_wake == '0, "A3 the rejected push wakes nobody");
    check(last_irq == 1'b0, "A4 the rejected push raises no interrupt");
    check(rd == 32'h28, "A5 the rejected push is not enqueued");
    ok = 1'b1;
    for (int i = 0; i < DEPTH; i++) begin
      rd32(POP);
      if (rd !== pushed[i]) ok = 1'b0;
    end
    check(ok, "A6 the eight accepted tasks drain in push order");
    rd32(STATUS);
    check(rd == 32'h10, "A7 the queue is empty after the drain");

    // ── B. Empty pop ──
    rd32(POP);
    check(rd == 32'h0, "B1 a pop from an empty queue returns 0");
    check(er == 1'b0, "B2 a pop from an empty queue is not an error");
    rd32(STATUS);
    check(rd == 32'h10, "B3 an empty pop does not underflow the count");
    wr32(PUSH, desc(16'hB001, 1, 3));
    rd32(POP);
    check(rd == desc(16'hB001, 1, 3), "B4 the next push and pop still pair up");

    // ── C. Hints ──
    wr32(WAKE_MASK, 32'h7C);           // core 1 masked out, still asleep
    wr32(PUSH, desc(16'hC001, 1, 0));
    rd32(STATUS);
    check(last_wake == '0, "C1 a masked-out target is not woken");
    wr32(WAKE_MASK, 32'h7E);
    next_sleep = 7'b111_1100;          // core 1 awake
    wr32(PUSH, desc(16'hC002, 1, 0));
    rd32(STATUS);
    check(last_wake == '0, "C2 a target that is already awake is not woken");
    next_sleep = 7'b111_1110;
    wr32(PUSH, desc(16'hC003, NUM_HARTS, 0));
    rd32(STATUS);
    check(last_wake == '0, "C3 hint == NUM_HARTS wakes nobody");
    wr32(PUSH, desc(16'hC004, 31, 0));
    rd32(STATUS);
    check(last_wake == '0, "C4 hint 31 wakes nobody");
    wr32(PUSH, desc(16'hC005, 4, 0));
    rd32(STATUS);
    check(last_wake == 7'b001_0000, "C5 a valid hint wakes only its core, the cycle after the push");
    rd32(STATUS);
    check(last_wake == '0, "C6 the wake pulse lasts one cycle");
    check(rd == 32'h05, "C7 tasks whose target was not woken stay queued");
    repeat (5) rd32(POP);

    // ── D. Priority never reorders ──
    pushed.delete();
    for (int p = 7; p >= 0; p--) begin
      pushed.push_back(desc(16'hD000 + 16'(p), 0, p));
      wr32(PUSH, pushed[$]);
    end
    ok = 1'b1;
    for (int i = 0; i < DEPTH; i++) begin
      rd32(POP);
      if (rd !== pushed[i]) ok = 1'b0;
    end
    check(ok, "D1 priorities 7..0 pop in push order");
    pushed.delete();
    popped.delete();
    for (int i = 0; i < 3; i++) begin
      pushed.push_back(desc(16'hD100 + 16'(i), 0, (i * 5) % 8));
      wr32(PUSH, pushed[$]);
    end
    rd32(POP);
    popped.push_back(rd);
    for (int i = 3; i < 7; i++) begin
      pushed.push_back(desc(16'hD100 + 16'(i), 0, (i * 5) % 8));
      wr32(PUSH, pushed[$]);
    end
    repeat (6) begin
      rd32(POP);
      popped.push_back(rd);
    end
    ok = popped.size() == pushed.size();
    foreach (pushed[i]) if (ok && popped[i] !== pushed[i]) ok = 1'b0;
    check(ok, "D2 order holds across pointer wrap-around");

    // ── E. Back-to-back pops ──
    wr32(PUSH, desc(16'hE001, 0, 0));
    wr32(PUSH, desc(16'hE002, 0, 0));
    wr32(PUSH, desc(16'hE003, 0, 0));
    rd32(POP);
    r1 = rd;
    rd32(POP);                         // the very next cycle
    r2 = rd;
    check(r1 == desc(16'hE001, 0, 0) && r2 == desc(16'hE002, 0, 0),
          "E1 pops in consecutive cycles get different tasks, in order");
    rd32(STATUS);
    check(rd == 32'h01, "E2 two consecutive pops remove exactly two tasks");
    rd32(POP);

    // ── F. Partial writes ──
    op(1'b1, PUSH, desc(16'hF001, 1, 0), 4'h3, rd, er, xr, xe);
    check(er == 1'b1, "F1 a partial-strobe push is a bus error");
    rd32(STATUS);
    check(rd == 32'h10, "F2 a partial-strobe push is not enqueued");
    op(1'b1, WAKE_MASK, 32'h0, 4'h1, rd, er, xr, xe);
    check(er == 1'b1, "F3 a partial-strobe WAKE_MASK write is a bus error");
    rd32(WAKE_MASK);
    check(rd == 32'h7E, "F4 a partial-strobe WAKE_MASK write changes nothing");

    // ── G. Random operations against the reference queue ──
    // Pushes and pops are about equally likely, so the queue walks between
    // empty and full. Hints cover 0..31, so out-of-range targets occur.
    // Partial-strobe writes go only to TASK_PUSH and WAKE_MASK. A partial
    // write to WAKE_REQ or PARK_REQ is answered with an error but still
    // pulses its cores (tdu.sv builds those pulses without wstrb), so this
    // model would flag it; it is left out until the RTL decides.
    mismatches = 0;
    full_hits  = 0;
    empty_hits = 0;
    for (int n = 0; n < RANDOM_OPS; n++) begin
      r = rnd();
      if (r[31:28] == 4'h0) next_sleep = NUM_HARTS'(rnd());
      sel = rnd() % 100;
      if (sel < 33) begin
        if (model_q.size() == DEPTH) full_hits++;
        op(1'b1, PUSH, rnd(), 4'hF, rd, er, xr, xe);
      end else if (sel < 66) begin
        if (model_q.size() == 0) empty_hits++;
        op(1'b0, POP, 32'h0, 4'hF, rd, er, xr, xe);
      end else if (sel < 74) op(1'b0, STATUS, 32'h0, 4'hF, rd, er, xr, xe);
      else if (sel < 80) op(1'b1, WAKE_MASK, rnd(), 4'hF, rd, er, xr, xe);
      else if (sel < 84) op(1'b0, WAKE_MASK, 32'h0, 4'hF, rd, er, xr, xe);
      else if (sel < 87) op(1'b1, WAKE_REQ, rnd(), 4'hF, rd, er, xr, xe);
      else if (sel < 91) op(1'b1, PUSH, rnd(), 4'(rnd() % 15), rd, er, xr, xe);
      else if (sel < 94) op(1'b1, WAKE_MASK, rnd(), 4'(rnd() % 15), rd, er, xr, xe);
      else begin
        idle();
        continue;
      end
      if (er !== xe || (!req.write && rd !== xr)) begin
        mismatches++;
        if (mismatches <= 5)
          $display("[RND] op %0d addr 0x%02h: got %h/%b, expected %h/%b",
                   n, req.addr, rd, er, xr, xe);
      end
    end
    idle();
    repeat (3) @(posedge clk);
    $display("[INFO] random run: %0d pushes to a full queue, %0d pops of an empty one",
             full_hits, empty_hits);
    check(mismatches == 0, $sformatf("G1 %0d random operations match the reference queue", RANDOM_OPS));
    check(wake_mismatches == 0, "G2 core_wake matched the model in every cycle of the run");
    check(task_wake_bits <= irq_pulses, "G3 task wakes never outnumber accepted pushes");
    check(irq_pulses == accepted_pushes, "G4 one interrupt per accepted push");

    $display("\n=== TDU CORNER TB: %0d/%0d checks passed ===", checks - fails, checks);
    if (fails == 0) $finish;
    else $fatal(1, "TDU corner TB: %0d of %0d checks failed", fails, checks);
  end

  initial begin
    #(2ms);
    $fatal(1, "TDU corner TB watchdog timeout");
  end

endmodule
