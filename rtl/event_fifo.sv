// Synchronous FIFO for the event log (R13). First-word-fall-through: dout shows
// the oldest entry (0 when empty). A push when full is dropped and flagged.
module event_fifo #(
  parameter int W     = 8,
  parameter int DEPTH = 16                 // power of two
)(
  input  logic                   clk,
  input  logic                   rst_n,
  input  logic                   push,
  input  logic [W-1:0]           din,
  input  logic                   pop,
  output logic [W-1:0]           dout,
  output logic [$clog2(DEPTH):0] count,
  output logic                   evt_overflow
);
  localparam int AW = $clog2(DEPTH);

  logic [W-1:0] mem [0:DEPTH-1];
  logic [AW:0]  wptr, rptr;

  wire full  = (count == DEPTH);
  wire empty = (count == 0);

  assign count = wptr - rptr;
  assign dout  = empty ? '0 : mem[rptr[AW-1:0]];

  always_ff @(posedge clk)
    if (push && !full) mem[wptr[AW-1:0]] <= din;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      wptr         <= '0;
      rptr         <= '0;
      evt_overflow <= 1'b0;
    end else begin
      evt_overflow <= push && full;
      if (push && !full) wptr <= wptr + 1'b1;
      if (pop && !empty) rptr <= rptr + 1'b1;
    end
endmodule
