// SMBus / I2C target with a byte-addressed register interface.
//
// Supported transactions (S = start, Sr = repeated start, P = stop, A/N = ack/nack):
//   Write:  S | ADDR+W | A | cmd | A | data | A | data | A ... | P   (auto-increment)
//   Read:   S | ADDR+W | A | cmd | A | Sr | ADDR+R | A | data | A | data | N | P
//   A read without a cmd byte continues from the current pointer.
//
// Open drain: sda_oe = 1 pulls SDA low; the target never drives SDA high.
// SDA only changes while SCL is low (on the filtered SCL falling edge).
// Timeout (R14): SCL held low for TIMEOUT cycles mid-transaction resets the FSM.
// Not implemented (exercises): PEC, clock stretching, ARP, block-read byte count.
module smbus_target #(
  parameter logic [6:0] ADDR    = 7'h40,
  parameter int         FILT    = 3,        // glitch filter, cycles (spike suppression)
  parameter int         TIMEOUT = 625000    // SCL-low timeout, cycles (25 ms at 25 MHz)
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       scl_i,
  input  logic       sda_i,
  output logic       sda_oe,
  output logic [7:0] reg_addr,
  output logic [7:0] reg_wdata,
  output logic       reg_we,                // one-cycle write strobe
  output logic       reg_re,                // one-cycle strobe when a read byte is loaded
  input  logic [7:0] reg_rdata,             // combinational read data for reg_addr
  output logic       evt_timeout
);
  // ---------------- input conditioning ----------------
  logic scl, sda, scl_d, sda_d;

  sync_debounce #(.W(2), .DEBOUNCE(FILT), .RESET_VAL(2'b11)) u_filt (
    .clk(clk), .rst_n(rst_n), .din({scl_i, sda_i}), .dout({scl, sda})
  );

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      scl_d <= 1'b1;
      sda_d <= 1'b1;
    end else begin
      scl_d <= scl;
      sda_d <= sda;
    end

  wire scl_rise = scl & ~scl_d;
  wire scl_fall = ~scl & scl_d;
  wire start_c  = scl & scl_d & sda_d & ~sda;   // SDA falls while SCL high
  wire stop_c   = scl & scl_d & ~sda_d & sda;   // SDA rises while SCL high

  // ---------------- protocol FSM ----------------
  localparam logic [3:0] IDLE      = 4'd0,
                         ADDR_S    = 4'd1,
                         ADDR_ACK  = 4'd2,
                         CMD       = 4'd3,
                         CMD_ACK   = 4'd4,
                         WDATA     = 4'd5,
                         WDATA_ACK = 4'd6,
                         RDATA     = 4'd7,
                         RDATA_ACK = 4'd8;

  localparam int TOW = $clog2(TIMEOUT + 1);
  localparam logic [TOW-1:0] TO_VAL = TIMEOUT;

  logic [3:0]     st;
  logic [7:0]     shreg, txbyte, ptr;
  logic [3:0]     bitcnt;
  logic           rw, mack;
  logic [TOW-1:0] lowcnt;

  assign reg_addr = ptr;

  wire receiving = (st == ADDR_S) || (st == CMD) || (st == WDATA);

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st          <= IDLE;
      shreg       <= '0;
      txbyte      <= '0;
      ptr         <= '0;
      bitcnt      <= '0;
      rw          <= 1'b0;
      mack        <= 1'b0;
      sda_oe      <= 1'b0;
      reg_wdata   <= '0;
      reg_we      <= 1'b0;
      reg_re      <= 1'b0;
      lowcnt      <= '0;
      evt_timeout <= 1'b0;
    end else begin
      reg_we      <= 1'b0;
      reg_re      <= 1'b0;
      evt_timeout <= 1'b0;

      // SMBus clock-low timeout
      if (st == IDLE || scl) lowcnt <= '0;
      else if (lowcnt != TO_VAL) lowcnt <= lowcnt + 1'b1;

      if (st != IDLE && lowcnt == TO_VAL) begin
        st          <= IDLE;
        sda_oe      <= 1'b0;
        evt_timeout <= 1'b1;
      end else if (start_c) begin                 // start or repeated start
        st     <= ADDR_S;
        bitcnt <= '0;
        sda_oe <= 1'b0;
      end else if (stop_c) begin
        st     <= IDLE;
        sda_oe <= 1'b0;
      end else begin
        // ---- shift in on SCL rising ----
        if (scl_rise && receiving) begin
          shreg  <= {shreg[6:0], sda};
          bitcnt <= bitcnt + 1'b1;
        end
        if (scl_rise && st == RDATA)
          bitcnt <= bitcnt + 1'b1;
        if (scl_rise && st == RDATA_ACK) begin
          mack <= ~sda;                           // master ACK = SDA low
          if (!sda) ptr <= ptr + 1'b1;            // next byte's address, ready by the fall
        end

        // ---- act on SCL falling ----
        if (scl_fall) begin
          case (st)
            ADDR_S:
              if (bitcnt == 4'd8) begin
                bitcnt <= '0;
                if (shreg[7:1] == ADDR) begin
                  rw     <= shreg[0];
                  sda_oe <= 1'b1;                 // ACK our address
                  st     <= ADDR_ACK;
                end else begin
                  st <= IDLE;                     // not us: ignore until next start
                end
              end

            ADDR_ACK:
              if (!rw) begin
                sda_oe <= 1'b0;
                st     <= CMD;
              end else begin
                txbyte <= reg_rdata;
                reg_re <= 1'b1;
                sda_oe <= ~reg_rdata[7];          // drive MSB
                bitcnt <= '0;
                st     <= RDATA;
              end

            CMD:
              if (bitcnt == 4'd8) begin
                bitcnt <= '0;
                ptr    <= shreg;
                sda_oe <= 1'b1;
                st     <= CMD_ACK;
              end

            CMD_ACK: begin
              sda_oe <= 1'b0;
              st     <= WDATA;
            end

            WDATA:
              if (bitcnt == 4'd8) begin
                bitcnt    <= '0;
                reg_wdata <= shreg;
                reg_we    <= 1'b1;                // reg_addr = ptr
                sda_oe    <= 1'b1;
                st        <= WDATA_ACK;
              end

            WDATA_ACK: begin
              sda_oe <= 1'b0;
              ptr    <= ptr + 1'b1;
              st     <= WDATA;
            end

            RDATA:
              if (bitcnt == 4'd8) begin
                bitcnt <= '0;
                sda_oe <= 1'b0;                   // release for master ACK/NACK
                st     <= RDATA_ACK;
              end else begin
                sda_oe <= ~txbyte[3'd7 - bitcnt[2:0]];
              end

            RDATA_ACK:
              if (mack) begin
                txbyte <= reg_rdata;
                reg_re <= 1'b1;
                sda_oe <= ~reg_rdata[7];
                bitcnt <= '0;
                st     <= RDATA;
              end else begin
                st <= IDLE;                       // NACK: master ends the read
              end

            default: ;
          endcase
        end
      end
    end
endmodule
