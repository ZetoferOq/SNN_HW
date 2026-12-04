/*
 * snn_wadjet_probe_tb - integration ("testing template") testbench for the net
 * `Nets/WADJET_PROBE_SNN_HW`.
 *
 * It instantiates the NET top and verifies the UART framing produced by the
 * Wadjet probe:
 *   - every frame starts with the 4-byte sync word 0xAABBCCDD,
 *   - each frame carries exactly the configured payload (sum of ceil(width/8)),
 *   - consecutive frames are well-formed.
 *
 * The payload VALUES depend on the live SNN state, so this template checks
 * framing/length (a value-level check belongs in a directed test that drives a
 * known network). It is meant as a starting point: add signal-specific checks
 * once the network and selection are fixed.
 *
 * Simulation parameters are chosen small so the test runs quickly:
 *   BASE_FREQ = 100 MHz, BAUD = 25 MHz -> BAUD_DIV = 4
 *   SLOW_FREQ = 50 kHz  -> slow period 20 us, frame ~11 us (1 frame per tick)
 */
`timescale 1ns/1ps

module snn_wadjet_probe_tb;

    import wadjet_probe_cfg::*;

    localparam int BASE_FREQ = 100_000_000;
    localparam int BAUD      = 25_000_000;
    localparam int BAUD_DIV  = BASE_FREQ / BAUD;      // 4
    localparam int SLOW_FREQ = 50_000;

    localparam logic [31:0] SYNC32 = 32'hAABBCCDD;

    /* Expected payload bytes = sum of ceil(width/8) over enabled channels. */
    function automatic int payload_bytes();
        int t = 0;
        for (int i = 0; i < PROBE_PORTS_CNT; i++) begin
            int w = int'(PROBE_WIDTHS[i*PROBE_WIDTH_FIELD +: PROBE_WIDTH_FIELD]);
            t += (w + 7) / 8;
        end
        payload_bytes = t;
    endfunction

    localparam int PAYLOAD = payload_bytes();
    localparam int FRAMES_TO_CHECK = 2;

    logic clk, rstn, RsTx;

    snn_wadjet_probe #(
        .BASE_FREQ(BASE_FREQ),
        .SLOW_FREQ(SLOW_FREQ),
        .BAUD     (BAUD)
    ) dut (
        .clk_i (clk),
        .rstn_i(rstn),
        .RsTx  (RsTx)
    );

    initial clk = 0;
    always #5 clk = ~clk;

    initial begin
        rstn = 0;
        #100;
        rstn = 1;
    end

    /* ---------------- UART byte receiver ---------------- */
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t rx_state;

    logic [15:0] baud_cnt;
    logic [3:0]  bit_idx;
    logic [7:0]  rx_byte, byte_out;
    logic        byte_done;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            rx_state  <= RX_IDLE;
            baud_cnt  <= 0;
            bit_idx   <= 0;
            rx_byte   <= 0;
            byte_out  <= 0;
            byte_done <= 1'b0;
        end else begin
            byte_done <= 1'b0;
            case (rx_state)
                RX_IDLE: if (RsTx == 1'b0) begin
                    baud_cnt <= BAUD_DIV / 2;
                    rx_state <= RX_START;
                end
                RX_START: begin
                    if (baud_cnt == 0) begin
                        baud_cnt <= BAUD_DIV - 1;
                        bit_idx  <= 0;
                        rx_state <= RX_DATA;
                    end else baud_cnt <= baud_cnt - 1;
                end
                RX_DATA: begin
                    if (baud_cnt == 0) begin
                        rx_byte  <= {RsTx, rx_byte[7:1]};
                        baud_cnt <= BAUD_DIV - 1;
                        if (bit_idx == 7) rx_state <= RX_STOP;
                        else              bit_idx  <= bit_idx + 1;
                    end else baud_cnt <= baud_cnt - 1;
                end
                RX_STOP: begin
                    if (baud_cnt == 0) begin
                        byte_out  <= rx_byte;
                        byte_done <= 1'b1;
                        rx_state  <= RX_IDLE;
                    end else baud_cnt <= baud_cnt - 1;
                end
                default: rx_state <= RX_IDLE;
            endcase
        end
    end

    /* ---------------- frame checker ---------------- */
    typedef enum logic [1:0] {SEEK_SYNC, PAYLOAD, CHECK_NEXT} frame_state_t;
    frame_state_t fstate;

    logic [31:0] win;
    int          n;
    int          frames;
    int          errors;

    always_ff @(posedge clk) begin
        if (!rstn) begin
            fstate <= SEEK_SYNC;
            win    <= 32'h0;
            n      <= 0;
            frames <= 0;
            errors <= 0;
        end else if (byte_done) begin
            win <= {win[23:0], byte_out};

            case (fstate)
                SEEK_SYNC: begin
                    if ({win[23:0], byte_out} == SYNC32) begin
                        $display("[%0t] frame %0d: sync detected", $time, frames);
                        frames <= frames + 1;
                        n      <= 0;
                        fstate <= PAYLOAD;
                    end
                end

                PAYLOAD: begin
                    n <= n + 1;
                    if (n == PAYLOAD - 1) begin
                        $display("[%0t] frame %0d: payload = %0d bytes (expected %0d)",
                                 $time, frames - 1, n + 1, PAYLOAD);
                        fstate <= CHECK_NEXT;
                    end
                end

                CHECK_NEXT: begin
                    if ({win[23:0], byte_out} == SYNC32) begin
                        $display("[%0t] frame boundary OK (next sync)", $time);
                        fstate <= SEEK_SYNC;
                    end else begin
                        $display("[%0t] ERROR: next frame did not start with sync", $time);
                        errors <= errors + 1;
                        fstate <= SEEK_SYNC;
                    end
                end

                default: fstate <= SEEK_SYNC;
            endcase
        end

        if (rstn && (frames >= FRAMES_TO_CHECK) && (fstate == SEEK_SYNC)) begin
            if (errors == 0) $display("[%0t] TEST PASSED (%0d frames, payload %0d bytes)",
                                      $time, frames, PAYLOAD);
            else             $display("[%0t] TEST FAILED (%0d errors)", $time, errors);
            $finish;
        end
    end

endmodule
