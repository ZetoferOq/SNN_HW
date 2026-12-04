module tick_pulse_sync (
    input  logic clk_src_i,
    input  logic clk_dst_i,
    input  logic rstn_i,
    output logic pulse_o
);
    /* Source toggle: one transition per clk_src_i period */
    logic tgl_src;
    always_ff @(posedge clk_src_i or negedge rstn_i) begin
        if (!rstn_i) tgl_src <= 1'b0;
        else         tgl_src <= ~tgl_src;
    end

    /* Destination: 2-FF synchroniser + edge detect. */
    (* ASYNC_REG = "TRUE" *) logic [1:0] tgl_sync;
    (* ASYNC_REG = "TRUE" *) logic       tgl_sync_d;
    always_ff @(posedge clk_dst_i or negedge rstn_i) begin
        if (!rstn_i) begin
            tgl_sync   <= '0;
            tgl_sync_d <= 1'b0;
        end else begin
            tgl_sync   <= {tgl_sync[0], tgl_src};   // 2-FF synchroniser
            tgl_sync_d <= tgl_sync[1];
        end
    end

    /* 1-cycle pulse, ~2 clk_dst_i after each source tick, when data is settled */
    assign pulse_o = tgl_sync[1] ^ tgl_sync_d;

endmodule
