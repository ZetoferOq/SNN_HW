/*
 * wadjet_uart_probe_tb - verifies the universal probe:
 *   - Variable channel widths (16/24/32/8 bits),
 *   - Disabled channels (width 0) are skipped,
 *   - Every bit of each value is transmitted (LSB first),
 *   - Frame = [sync][ch0..ch5] with a coherent snapshot.
 *
 * Simulation uses a small baud divider to run fast: CLK_FREQ = 100 MHz, BAUD = 25 MHz -> BAUD_DIV = 4
 */
`timescale 1ns/1ps

module wadjet_uart_probe_tb;

    localparam int CLK_FREQ  = 100_000_000;
    localparam int BAUD      = 25_000_000;
    localparam int BAUD_DIV  = CLK_FREQ / BAUD;  // 4
    localparam int PORTS_CNT = 6;
    localparam int MSG_WIDTH = 64;
    localparam logic [31:0] SYNC_WORD = 32'hAABBCCDD;

    /* ch0=16b, ch1=32b, ch2=off, ch3=24b, ch4=off, ch5=8b */
    localparam logic [PORTS_CNT*8-1:0] WIDTHS = 48'h08_00_18_00_20_10;

    localparam int NBYTES = 4 + 2 + 4 + 3 + 1;  // sync + ch0 + ch1 + ch3 + ch5 = 14

    logic clk, rstn, RsTx, busy;

    wadjet_probe_if #(.MAX_WIDTH(MSG_WIDTH), .PORTS_CNT(PORTS_CNT)) probe ();

    /* Known channel values (sign-extended into the bus slot) */
    assign probe.value[0] = 64'hFFFF_FFFF_FFFF_BEEF;  // 16-bit 0xBEEF
    assign probe.value[1] = 64'hFFFF_FFFF_89AB_CDEF;  // 32-bit 0x89ABCDEF
    assign probe.value[2] = 64'h0;                    // disabled
    assign probe.value[3] = 64'h0000_0000_0012_3456;  // 24-bit 0x123456
    assign probe.value[4] = 64'h0;                    // disabled
    assign probe.value[5] = 64'h0000_0000_0000_005A;  // 8-bit  0x5A

    wadjet_uart_probe #(
        .PORTS_CNT  (PORTS_CNT),
        .MSG_WIDTH  (MSG_WIDTH),
        .CLK_FREQ   (CLK_FREQ),
        .BAUD       (BAUD),
        .SYNC_EN    (1'b1),
        .SYNC_WORD  (SYNC_WORD),
        .WIDTH_FIELD(8),
        .WIDTHS     (WIDTHS)
    ) dut (
        .clk_i     (clk),
        .rstn_i    (rstn),
        .snap_req_i(1'b1),  // Free-running: one frame after another
        .probe_i   (probe),
        .tx_o      (RsTx),
        .busy_o    (busy)
    );

    initial clk = 0;
    always #5 clk = ~clk;

    initial begin
        rstn = 0;
        #100;
        rstn = 1;
    end

    /* Expected byte stream. */
    localparam logic [7:0] EXPECTED [0:NBYTES-1] = '{
        8'hDD, 8'hCC, 8'hBB, 8'hAA,  // sync 0xAABBCCDD (little-endian)
        8'hEF, 8'hBE,                // ch0 : 0xBEEF
        8'hEF, 8'hCD, 8'hAB, 8'h89,  // ch1 : 0x89ABCDEF
        8'h56, 8'h34, 8'h12,         // ch3 : 0x123456
        8'h5A                        // ch5 : 0x5A
    };

    /* ---------------- UART receiver ---------------- */
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t state;

    logic [15:0] baud_cnt;
    logic [3:0]  bit_idx;
    logic [7:0]  rx_byte;
    logic [7:0]  rb [0:NBYTES-1];
    int          bc;  // Received byte count

    always_ff @(posedge clk) begin
        if (!rstn) begin
            state    <= RX_IDLE;
            baud_cnt <= 0;
            bit_idx  <= 0;
            rx_byte  <= 0;
            bc       <= 0;
        end else begin
            case (state)
                RX_IDLE: begin
                    if (RsTx == 1'b0) begin
                        baud_cnt <= BAUD_DIV / 2;
                        state    <= RX_START;
                    end
                end
                RX_START: begin
                    if (baud_cnt == 0) begin
                        baud_cnt <= BAUD_DIV - 1;
                        bit_idx  <= 0;
                        state    <= RX_DATA;
                    end else begin
                        baud_cnt <= baud_cnt - 1;
                    end
                end
                RX_DATA: begin
                    if (baud_cnt == 0) begin
                        rx_byte  <= {RsTx, rx_byte[7:1]};  // LSB first
                        baud_cnt <= BAUD_DIV - 1;
                        if (bit_idx == 7) state <= RX_STOP;
                        else              bit_idx <= bit_idx + 1;
                    end else begin
                        baud_cnt <= baud_cnt - 1;
                    end
                end
                RX_STOP: begin
                    if (baud_cnt == 0) begin
                        if (bc < NBYTES)
                            rb[bc] <= rx_byte;
                        bc    <= bc + 1;
                        state <= RX_IDLE;
                    end else begin
                        baud_cnt <= baud_cnt - 1;
                    end
                end
                default: state <= RX_IDLE;
            endcase
        end
    end

    /* Verification one cycle after the last byte is stored */
    int errors = 0;

    always_ff @(posedge clk) begin
        if (rstn && (bc == NBYTES)) begin
            for (int i = 0; i < NBYTES; i++) begin
                if (rb[i] === EXPECTED[i])
                    $display("[%0t] byte[%0d] = 0x%02h  PASS", $time, i, rb[i]);
                else begin
                    $display("[%0t] byte[%0d] = 0x%02h  FAIL (expected 0x%02h)",
                             $time, i, rb[i], EXPECTED[i]);
                    errors = errors + 1;
                end
            end
            if (errors == 0) $display("[%0t] FRAME OK", $time);
            else             $display("[%0t] FRAME FAILED (%0d errors)", $time, errors);
            $finish;
        end
    end

endmodule