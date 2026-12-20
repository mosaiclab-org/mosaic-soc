// Technology pad cells for ICS55 (ICsprout55 9-track SVT). See
// hw/asic/gf180/tc_pad.sv for why this is a per-PDK file rather than a cell
// instantiated in the wrappers.
//
// UNMEASURED. X4 is chosen to match GF180's _4, not because 4 is right for
// this process. Nothing has been synthesised or timed on ICS55 here yet.

// Tristate pad driver. Drives `pad_io` from `d_i` when `en_i` is high, and
// releases it to Z otherwise -- the same contract as the GF180 variant.
module tc_pad_tristate (
    input  logic en_i,
    input  logic d_i,
    output wire  pad_io
);

  // Port direction is `output`, not `inout`, for the reason given in the
  // GF180 and IHP variants (yosys-slang issue #143).

  // POLARITY: TBUFX4_9TSVT is bufif1(Y, A, OE) -- enable ACTIVE HIGH, as
  // GF180's bufz is and unlike IHP's ebufn. So en_i connects directly.
  TBUFX4_9TSVT u_pad_drv (
      .A (d_i),
      .OE(en_i),
      .Y (pad_io)
  );

endmodule
