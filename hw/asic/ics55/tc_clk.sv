// Copyright 2019 ETH Zurich and University of Bologna.
// Copyright and related rights are licensed under the Solderpad Hardware
// License, Version 0.51 (the "License"); you may not use this file except in
// compliance with the License. You may obtain a copy of the License at
// http://solderpad.org/licenses/SHL-0.51. Unless required by applicable law
// or agreed to in writing, software, hardware and materials distributed under
// this License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR
// CONDITIONS OF ANY KIND, either express or implied. See the License for the
// specific language governing permissions and limitations under the License.

module tc_clk_and2 (
  input  logic clk0_i,
  input  logic clk1_i,
  output logic clk_o
);

  assign clk_o = clk0_i & clk1_i;

endmodule

// Bound to a clock buffer cell, as GF180's is, because the eFPGA's UserCLK
// needs one (hw/efpga/mosaic_efpga.sv). The 7-track library has no separate
// clock-buffer family, so this is a plain BUF; ECC's own CTS uses BUFX8 to
// BUFX20. X8 is a starting point, not a measured choice.
module tc_clk_buffer (
  input  logic clk_i,
  output logic clk_o
);

  BUFX8H7R u_buf (
      .A(clk_i),
      .Y(clk_o)
  );

endmodule

// Description: Behavioral model of an integrated clock-gating cell (ICG)
// ---- tc_clk_gating replaced for ICS55 (ics55_LLSC_H7CR, 7-track RVT) ----
// Same reason as the GF180 and IHP variants: the generic behavioural latch
// has no standard cell to map to and survives synthesis as an unmapped
// $_DLATCH_N_. Bound to the library's latch-based clock gate instead.
// Everything else in this file is verbatim from
// hw/vendor/pulp_platform/tech_cells_generic/src/rtl/tc_clk.sv.
//
// ICGX1H7R is (CK, E, ECK), with no test-enable pin: like IHP's lgcp_1 and
// unlike GF180's icgtp_1. So test_en_i is OR'd into the enable outside the
// cell, which holds the clock on during scan. Read from the library's own
// Verilog model: latch on ~CK of E, ECK = latch & CK.
//
// ECC's ICS55 profile lists ICG* as dont_use, which stops synthesis from
// inferring clock gates. It does not remove one instantiated here.
module tc_clk_gating #(
    // Kept for interface compatibility with the generic cell.
    parameter bit IS_FUNCTIONAL = 1'b1
) (
    input  logic clk_i,
    input  logic en_i,
    input  logic test_en_i,
    output logic clk_o
);

  logic gate_en;
  assign gate_en = en_i | test_en_i;

  ICGX1H7R u_icg (
      .CK (clk_i),
      .E  (gate_en),
      .ECK(clk_o)
  );

endmodule

module tc_clk_inverter (
  input  logic clk_i,
  output logic clk_o
);

  assign clk_o = ~clk_i;

endmodule

// Warning: Typical clock mux cells of a technologies std cell library ARE NOT
// GLITCH FREE!! The only difference to a regular multiplexer cell is that they
// feature balanced rise- and fall-times. In other words: SWITCHING FROM ONE
// CLOCK TO THE OTHER CAN INTRODUCE GLITCHES. ALSO, GLITCHES ON THE SELECT LINE
// DIRECTLY TRANSLATE TO GLITCHES ON THE OUTPUT CLOCK!! This cell is only
// intended to be used for quasi-static switching between clocks when one of the
// clocks is anyway inactive or if the downstream logic remains gated or in
// reset state during the transition phase. If you need dynamic switching
// between arbitrary input clocks without introducing glitches, have a look at
// the clk_mux_glitch_free cell in the pulp-platform/common_cells repository.
module tc_clk_mux2 (
  input  logic clk0_i,
  input  logic clk1_i,
  input  logic clk_sel_i,
  output logic clk_o
);

  assign clk_o = (clk_sel_i) ? clk1_i : clk0_i;

endmodule

module tc_clk_xor2 (
  input  logic clk0_i,
  input  logic clk1_i,
  output logic clk_o
);

  assign clk_o = clk0_i ^ clk1_i;

endmodule

module tc_clk_or2 (
  input logic clk0_i,
  input logic clk1_i,
  output logic clk_o
);

  assign clk_o = clk0_i | clk1_i;

endmodule

`ifndef SYNTHESIS
module tc_clk_delay #(
  parameter int unsigned Delay = 300ps
) (
  input  logic in_i,
  output logic out_o
);

// pragma translate_off
`ifndef VERILATOR
  assign #(Delay) out_o = in_i;
`endif
// pragma translate_on

endmodule
`endif
