// Reset synchronizer: asynchronous assert, synchronous deassert.
module rst_sync (
  input  logic clk,
  input  logic arst_n,
  output logic rst_n
);
  (* ASYNC_REG = "TRUE" *) logic [1:0] r;

  always_ff @(posedge clk or negedge arst_n)
    if (!arst_n) r <= 2'b00;
    else         r <= {r[0], 1'b1};

  assign rst_n = r[1];
endmodule
