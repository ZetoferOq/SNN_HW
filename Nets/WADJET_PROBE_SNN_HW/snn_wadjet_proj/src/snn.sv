module snn #(
    parameter int BASE_FREQ = 100000000,  // Hz
    //parameter int SLOW_FREQ = 100,        // Hz
    parameter int SLOW_FREQ = 250,        // Hz
    parameter int BAUD      = 115200
)(
    input  logic clk_i,
    input  logic rstn_i,
    output logic RsTx
);
    import wadjet_probe_cfg::*;

    logic slow_clk_raw;
    logic slow_clk;
    (* dont_touch = "true" *) clk_divider #(
        .TARGET_FREQUENCY(SLOW_FREQ),
        .BASE_FREQUENCY (BASE_FREQ)
    ) clk_div (
        .clk_i     (clk_i),
        .rstn_i    (rstn_i),
        .slow_clk_o(slow_clk_raw)
    );

    BUFG u_bufg_slow_clk (
        .I (slow_clk_raw),
        .O (slow_clk)
    );

    /* The universal bus (wires are in the slow domain). Params values are from wadjet_probe_cfg.sv */
    wadjet_probe_if #(
        .MAX_WIDTH(PROBE_MAX_WIDTH),
        .PORTS_CNT(PROBE_PORTS_CNT)
    ) probe ();

    /* Network (any Sia modules can go here) */
    logic signed [31:0] gen_pre_sig, gen_post_sig;
    signal_generator_const #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17),
        //.OUTPUT_SIGNAL_VALUE(32'h01900000)  // 200
        //.OUTPUT_SIGNAL_VALUE(32'h012c0000)  // 150
        //.OUTPUT_SIGNAL_VALUE(32'h00b40000)  // 90
        .OUTPUT_SIGNAL_VALUE(32'h00a00000)  // 80
    ) gen_pre (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_o(gen_pre_sig)
    );

    signal_generator_const #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17),
        .OUTPUT_SIGNAL_VALUE(32'h00640000)
    ) gen_post (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_o(gen_post_sig)
    );

    logic signed [31:0] dbg_soma_pre_u, dbg_soma_pre_v, dbg_soma_post_u, dbg_soma_post_v;  // Wadjet debug taps
    logic               spike_pre, spike_post;

    soma_izh #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17)
    ) soma_pre (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_i(gen_pre_sig),
        .spike_o(spike_pre),       // Debug Wadjet tap
        .dbg_u_o(dbg_soma_pre_u),  // Debug Wadjet tap
        .dbg_v_o(dbg_soma_pre_v)   // Debug Wadjet tap
    );

    soma_izh #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17)
    ) soma_post (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_i(gen_post_sig),
        .spike_o(spike_post),       // Debug Wadjet tap
        .dbg_u_o(dbg_soma_post_u),  // Debug Wadjet tap
        .dbg_v_o(dbg_soma_post_v)   // Debug Wadjet tap
    );

    logic signed [31:0] dbg_stp_nt_x, dbg_stp_nt_q, dbg_stp_nt_z, dbg_stp_nt_y;  // Wadjet debug taps
    stp #(
        .BIT_WIDTH(32),
        .FRAC_BITS(30)
    ) stp_inst (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .spike_i(spike_pre),
        .nt_y_o(dbg_stp_nt_y),      // Debug Wadjet tap
        .dbg_nt_x_o(dbg_stp_nt_x),  // Debug Wadjet tap
        .dbg_nt_z_o(dbg_stp_nt_z),  // Debug Wadjet tap
        .dbg_nt_q_o(dbg_stp_nt_q)   // Debug Wadjet tap
    );

    logic signed [31:0] dbg_stdp_trace_pre, dbg_stdp_trace_post, stdp_weight;  // Wadjet debug taps
    stdp #(
        .BIT_WIDTH(32),
        .FRAC_BITS(20)
    ) stdp_inst (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .spike_pre_i(spike_pre),
        .spike_post_i(spike_post),
        .weight_o(stdp_weight),                 // Debug Wadjet tap
        .dbg_trace_pre_o(dbg_stdp_trace_pre),   // Debug Wadjet tap
        .dbg_trace_post_o(dbg_stdp_trace_post)  // Debug Wadjet tap
    );

    logic signed [31:0] dbg_syn_weight, syn_signal;                              // Wadjet debug taps
    logic signed [31:0] dbg_syn_nt_x, dbg_syn_nt_z, dbg_syn_nt_q, dbg_syn_nt_y;  // Wadjet debug taps
    logic signed [31:0] dbg_syn_trace_pre, dbg_syn_trace_post;                   // Wadjet debug taps
    stp_stdp_synapse #(
        .SYN_BIT_WIDTH(32),
        .SYN_FRAC_BITS(17),
        .STP_BIT_WIDTH(32),
        .STP_FRAC_BITS(30),
        .STDP_BIT_WIDTH(32),
        .STDP_FRAC_BITS(20),
        .SCALING_FACTOR(32'h00280000)
    ) synapse_inst (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .spike_pre_i(spike_pre),
        .spike_post_i(spike_post),
        .signal_o(syn_signal),
        .dbg_weight_o(dbg_syn_weight),
        .dbg_nt_x_o(dbg_syn_nt_x),
        .dbg_nt_z_o(dbg_syn_nt_z),
        .dbg_nt_q_o(dbg_syn_nt_q),
        .dbg_nt_y_o(dbg_syn_nt_y),
        .dbg_trace_pre_o(dbg_syn_trace_pre),
        .dbg_trace_post_o(dbg_syn_trace_post)
    );

    /* =====================================================================
     *  SELECT UP TO 6 VALUES
     *  Width of channel N must equal PROBE_WIDTHS field N in wadjet_probe_cfg.
     * ===================================================================== */
    assign probe.value[0] = dbg_soma_pre_u;         //  32b : Soma_Izh  u
    assign probe.value[1] = dbg_soma_pre_v;         //  32b : Soma_Izh  v
    assign probe.value[2] = dbg_stp_nt_x;           //  32b : STP       nt_x
    assign probe.value[3] = dbg_stp_nt_q;           //  32b : STP       nt_q
    assign probe.value[4] = dbg_stp_nt_y;           //  32b : STP       nt_y_o
    assign probe.value[5] = stdp_weight;            //  32b : STDP      weight_o

    /* Examples for other selections:
     *   assign probe.value[0] = dbg_stdp_trace_pre;       // STDP trace_pre   (32b)
     *   assign probe.value[1] = dbg_stdp_trace_post;      // STDP trace_post  (32b)
     *   assign probe.value[2] = dbg_stp_nt_z;             // STP  nt_z        (32b)
     *   assign probe.value[3] = dbg_syn_weight;           // Synapse weight   (32b)
     *   assign probe.value[4] = {63'b0, spike_pre};       // a spike flag     (declare width 1)
     *   assign probe.value[5] = syn_signal;               // Synapse signal_o (32b)
     *   assign probe.value[0] = dbg_syn_nt_x;             // Synapse STP nt_x (32b)
     *   assign probe.value[1] = dbg_syn_nt_q;             // Synapse STP nt_q (32b)
     *   assign probe.value[2] = dbg_syn_nt_y;             // Synapse STP nt_y (32b)
     *   assign probe.value[3] = dbg_syn_trace_pre;        // Synapse STDP trace_pre  (32b)
     *   assign probe.value[4] = dbg_syn_trace_post;       // Synapse STDP trace_post (32b)
     */

    /* One frame per network tick: synchronise slow_clk into clk_i.
     * The CDC primitive lives in Wadjet/HW/Tick_Pulse_Sync_HW. */
    wire snap_req;
    tick_pulse_sync u_snap_sync (
        .clk_src_i(slow_clk),
        .clk_dst_i(clk_i),
        .rstn_i  (rstn_i),
        .pulse_o (snap_req)
    );

    /* Universal debug unit */
    wadjet_uart_probe #(
        .PORTS_CNT  (PROBE_PORTS_CNT),
        .MSG_WIDTH  (PROBE_MAX_WIDTH),
        .CLK_FREQ   (BASE_FREQ),
        .BAUD       (BAUD),
        .SYNC_EN    (1'b1),
        .WIDTH_FIELD(PROBE_WIDTH_FIELD),
        .WIDTHS     (PROBE_WIDTHS)
    ) probe_inst (
        .clk_i     (clk_i),
        .rstn_i    (rstn_i),
        .snap_req_i(snap_req),
        .probe_i   (probe),
        .tx_o      (RsTx)
    );

endmodule
