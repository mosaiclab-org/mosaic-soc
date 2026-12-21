// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

package gpu_pkg;

  // Why a kernel was stopped (STATUS.cause). Zero means no fault.
  typedef enum logic [3:0] {
    FaultNone       = 4'd0,
    FaultIllegal    = 4'd1,  // instruction the core does not implement
    FaultMisaligned = 4'd2,  // load, store or jump target
    FaultBranch     = 4'd3,  // active lanes disagree on a branch without a split
    FaultBarrier    = 4'd4,  // bad barrier id, or every live warp is waiting
    FaultSpawn      = 4'd5,  // wspawn onto a warp that is still running
    FaultStack      = 4'd6   // split and join do not nest
  } fault_e;

  localparam logic [6:0] OpLoad   = 7'h03;
  localparam logic [6:0] OpCustom = 7'h0b;  // Vortex thread and warp control
  localparam logic [6:0] OpFence  = 7'h0f;
  localparam logic [6:0] OpImm    = 7'h13;
  localparam logic [6:0] OpAuipc  = 7'h17;
  localparam logic [6:0] OpStore  = 7'h23;
  localparam logic [6:0] OpReg    = 7'h33;
  localparam logic [6:0] OpLui    = 7'h37;
  localparam logic [6:0] OpBranch = 7'h63;
  localparam logic [6:0] OpJalr   = 7'h67;
  localparam logic [6:0] OpJal    = 7'h6f;
  localparam logic [6:0] OpSystem = 7'h73;

  // funct3 of OpCustom with funct7 = 0, as in Vortex's vx_intrinsics.h.
  localparam logic [2:0] CtlTmc    = 3'd0;
  localparam logic [2:0] CtlWspawn = 3'd1;
  localparam logic [2:0] CtlSplit  = 3'd2;
  localparam logic [2:0] CtlJoin   = 3'd3;
  localparam logic [2:0] CtlBar    = 3'd4;
  localparam logic [2:0] CtlPred   = 3'd5;

  // CSR numbers, as in Vortex's VX_types.toml.
  localparam logic [11:0] CsrMscratch      = 12'h340;  // the kernel argument
  localparam logic [11:0] CsrThreadId      = 12'hcc0;
  localparam logic [11:0] CsrWarpId        = 12'hcc1;
  localparam logic [11:0] CsrCoreId        = 12'hcc2;
  localparam logic [11:0] CsrActiveWarps   = 12'hcc3;
  localparam logic [11:0] CsrActiveThreads = 12'hcc4;
  localparam logic [11:0] CsrNumThreads    = 12'hfc0;
  localparam logic [11:0] CsrNumWarps      = 12'hfc1;
  localparam logic [11:0] CsrNumCores      = 12'hfc2;

endpackage
