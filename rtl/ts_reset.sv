// ============================================================================
// ts_reset : resets of the system
//
// por_n: power on, the clocks run and the DDR memory is calibrated.  It resets everything.
// req:   the debugger (ndmreset) or software asks for a reset.  The DDR controller goes on, so it must not be left with half a
//        transaction, and no old answer may reach the new program:
//          RUN -> STOP   no new transaction starts at the memory (mem_halt), the open ones finish (mem_idle)
//              -> RESET  all masters, bridges and devices are in reset, until req has gone and HOLD clocks have passed
// ============================================================================
module ts_reset #(
    parameter int unsigned HOLD = 64
) (
    input  logic clk,
    input  logic por_n,     // asynchronous
    input  logic req,
    output logic mem_halt,
    input  logic mem_idle,  // other clock
    output logic por_c_n,   // power-on reset in clk, for the debug module
    output logic sys_n      // asynchronous for the other clocks: they need ts_rst_sync
);
  typedef enum logic [1:0] { RESET, RUN, STOP } st_e;
  st_e st;
  logic [15:0] n;
  logic idle, req_q;
  ts_rst_sync u_p (
      .clk,
      .arst_n(por_n),
      .rst_n (por_c_n)
  );
  ts_sync u_i (
      .clk,
      .rst_n(por_c_n),
      .d    (mem_idle),
      .q    (idle)
  );
  always_ff @(posedge clk or negedge por_c_n)
    if (!por_c_n) begin
      st       <= RESET;
      n        <= '0;
      req_q    <= 1'b0;
      sys_n    <= 1'b0;
      mem_halt <= 1'b1;
    end else begin
      req_q <= req;
      unique case (st)
        RESET: begin
          sys_n <= 1'b0;
          n     <= req_q ? '0 : n + 1'b1;
          if (n == 16'(HOLD)) begin
            st       <= RUN;
            sys_n    <= 1'b1;
            mem_halt <= 1'b0;
          end
        end
        RUN: begin
          n <= '0;
          if (req_q) begin
            st       <= STOP;
            mem_halt <= 1'b1;
          end
        end
        default: begin  // idle still shows the time before mem_halt during the first clocks
          n <= n + 1'b1;
          if ((idle && n >= 16'd16) || (&n)) begin
            st <= RESET;
            n  <= '0;
          end
        end
      endcase
    end
endmodule
