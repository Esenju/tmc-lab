// Minimal SMBus/I2C master for the board demo: one register write or one
// register read per transaction, to a fixed 7-bit target address.
//
//   write:  S | ADDR+W | A | reg | A | data | A | P
//   read:   S | ADDR+W | A | reg | A | Sr | ADDR+R | A | data | N | P
//
// Every symbol is one bit slot of four quarters. SCL is low in quarters 0 and 3
// and high in 1 and 2. SDA changes only in quarter 0 (SCL low), except for the
// START and STOP edges, which happen in quarter 2 (SCL high). SDA is sampled
// at the end of quarter 2. Open drain: the master only ever pulls lines low.
// No clock stretching or arbitration: it must be the only master on its bus.
module i2c_master_lite #(
  parameter int         QTR  = 63,      // cycles per quarter bit: 25 MHz / (4 * 63) = 99 kHz
  parameter logic [6:0] ADDR = 7'h40
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       start,             // accepted while !busy
  input  logic       rd,                // 1 = read reg_addr, 0 = write wdata to reg_addr
  input  logic [7:0] reg_addr,
  input  logic [7:0] wdata,
  output logic       busy,
  output logic       done,              // one-cycle pulse when the transaction ends
  output logic [7:0] rdata,
  output logic       nack,              // a byte was not acknowledged (valid with done)
  output logic       scl_low,           // 1 = pull SCL low
  output logic       sda_low,           // 1 = pull SDA low
  input  logic       sda_in             // SDA as seen on the bus
);
  localparam logic [2:0] OP_START  = 3'd0,
                         OP_RSTART = 3'd1,
                         OP_TX     = 3'd2,
                         OP_RX     = 3'd3,
                         OP_STOP   = 3'd4,
                         OP_END    = 3'd5;

  // Transaction programs, indexed by step.
  function automatic logic [2:0] op_of(input logic r, input logic [2:0] s);
    if (!r)
      case (s)
        3'd0:             op_of = OP_START;
        3'd1, 3'd2, 3'd3: op_of = OP_TX;      // address+W, reg, data
        3'd4:             op_of = OP_STOP;
        default:          op_of = OP_END;
      endcase
    else
      case (s)
        3'd0:       op_of = OP_START;
        3'd1, 3'd2: op_of = OP_TX;            // address+W, reg
        3'd3:       op_of = OP_RSTART;
        3'd4:       op_of = OP_TX;            // address+R
        3'd5:       op_of = OP_RX;            // data, then NACK
        3'd6:       op_of = OP_STOP;
        default:    op_of = OP_END;
      endcase
  endfunction

  function automatic logic [7:0] byte_of(input logic r, input logic [2:0] s,
                                         input logic [7:0] ra, input logic [7:0] wd);
    case (s)
      3'd1:    byte_of = {ADDR, 1'b0};
      3'd2:    byte_of = ra;
      3'd3:    byte_of = wd;                  // write only (read uses RSTART here)
      3'd4:    byte_of = {ADDR, 1'b1};        // read only
      default: byte_of = 8'h00;
    endcase
  endfunction

  logic        rd_q;
  logic [7:0]  reg_q, wdata_q, sh;
  logic [2:0]  step;
  logic [1:0]  q;
  logic [3:0]  bitn;                          // 0..7 data bits, 8 = ACK slot
  logic [15:0] tcnt;

  wire [2:0] op   = op_of(rd_q, step);
  wire       tick = (tcnt == QTR - 1);

  // Line levels for the current quarter (1 = pull low).
  logic scl_n, sda_n;
  always_comb begin
    scl_n = 1'b0;
    sda_n = 1'b0;
    case (op)
      OP_START:  begin scl_n = (q == 2'd3);               sda_n = (q >= 2'd2); end
      OP_RSTART: begin scl_n = (q == 2'd0) | (q == 2'd3); sda_n = (q >= 2'd2); end
      OP_TX:     begin scl_n = (q == 2'd0) | (q == 2'd3); sda_n = (bitn < 4'd8) & ~sh[7]; end
      OP_RX:     begin scl_n = (q == 2'd0) | (q == 2'd3); sda_n = 1'b0; end  // NACK = release
      OP_STOP:   begin scl_n = (q == 2'd0);               sda_n = (q <= 2'd1); end
      default: ;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      busy    <= 1'b0;
      done    <= 1'b0;
      nack    <= 1'b0;
      rdata   <= 8'h00;
      scl_low <= 1'b0;
      sda_low <= 1'b0;
      rd_q    <= 1'b0;
      reg_q   <= 8'h00;
      wdata_q <= 8'h00;
      sh      <= 8'h00;
      step    <= 3'd0;
      q       <= 2'd0;
      bitn    <= 4'd0;
      tcnt    <= 16'd0;
    end else begin
      done    <= 1'b0;
      scl_low <= busy & scl_n;
      sda_low <= busy & sda_n;

      if (!busy) begin
        if (start) begin
          busy    <= 1'b1;
          rd_q    <= rd;
          reg_q   <= reg_addr;
          wdata_q <= wdata;
          nack    <= 1'b0;
          step    <= 3'd0;
          q       <= 2'd0;
          bitn    <= 4'd0;
          tcnt    <= 16'd0;
        end
      end else if (op == OP_END) begin
        busy <= 1'b0;
        done <= 1'b1;
      end else if (!tick) begin
        tcnt <= tcnt + 16'd1;
      end else begin
        tcnt <= 16'd0;
        q    <= q + 2'd1;

        if (q == 2'd2) begin                  // end of SCL high: sample SDA
          if (op == OP_TX && bitn == 4'd8 && sda_in) nack <= 1'b1;
          if (op == OP_RX && bitn <  4'd8)           sh   <= {sh[6:0], sda_in};
        end

        if (q == 2'd3) begin                  // end of the bit slot
          if ((op == OP_TX || op == OP_RX) && bitn < 4'd8) begin
            bitn <= bitn + 4'd1;
            if (op == OP_TX) sh <= {sh[6:0], 1'b0};
          end else begin
            bitn <= 4'd0;
            if (op == OP_RX) rdata <= sh;
            step <= step + 3'd1;
            sh   <= byte_of(rd_q, step + 3'd1, reg_q, wdata_q);
          end
        end
      end
    end
endmodule
