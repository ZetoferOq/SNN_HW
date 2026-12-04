module snn #(
    parameter BIT_WIDTH = 32,
    parameter FRAC_BITS = 17,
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
    (* dont_touch = "true" *)  clk_divider #(
        .TARGET_FREQUENCY(SLOW_FREQ),
        .BASE_FREQUENCY (BASE_FREQ)
    ) clk_div (
        .clk_i(clk_i),
        .rstn_i(rstn_i),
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

    logic signed [BIT_WIDTH-1:0] signal_g0_n0, signal_g1_n1;
    logic spike_n0, spike_n1;

    (* dont_touch = "true" *) signal_generator_const #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17),
        //.OUTPUT_SIGNAL_VALUE(32'h00140000)  // 10
        //.OUTPUT_SIGNAL_VALUE(32'h003c0000)  // 30
        //.OUTPUT_SIGNAL_VALUE(32'h00640000)  // 50
        //.OUTPUT_SIGNAL_VALUE(32'h00680000)  // 52 - SPIKES
        //.OUTPUT_SIGNAL_VALUE(32'h006e0000)  // 55
        //.OUTPUT_SIGNAL_VALUE(32'h00780000)  // 60
        //.OUTPUT_SIGNAL_VALUE(32'h008c0000)  // 70
        //.OUTPUT_SIGNAL_VALUE(32'h00c80000)  // 100
        .OUTPUT_SIGNAL_VALUE(32'h01900000)  // 200
    ) gen_c_n0 (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_o(signal_g0_n0)
    );

    (* dont_touch = "true" *) signal_generator_const #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17),
        //.OUTPUT_SIGNAL_VALUE(32'h00140000)  // 10
        //.OUTPUT_SIGNAL_VALUE(32'h003c0000)  // 30
        .OUTPUT_SIGNAL_VALUE(32'h00640000)  // 50
        //.OUTPUT_SIGNAL_VALUE(32'h00780000)  // 60
        //.OUTPUT_SIGNAL_VALUE(32'h008c0000)  // 70
        //.OUTPUT_SIGNAL_VALUE(32'h00c80000)  // 100
    ) gen_c_n1 (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_o(signal_g1_n1)
    );

    logic signed [BIT_WIDTH-1:0] dbg_neuron_0_u, dbg_neuron_0_v;  // Wadjet debug taps
    (* dont_touch = "true" *) soma_izh #(
        .BIT_WIDTH(32),
        .FRAC_BITS(17)
    ) neuron_0 (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .signal_i(signal_g0_n0),
        .spike_o(spike_n0),        // Debug Wadjet tap
        .dbg_u_o(dbg_neuron_0_u),  // Debug Wadjet tap
        .dbg_v_o(dbg_neuron_0_v)   // Debug Wadjet tap
    );

    logic signed [BIT_WIDTH-1:0] signal_n1_i [2];
    assign signal_n1_i[0] = signal_g1_n1;
    logic signed [BIT_WIDTH-1:0] dbg_neuron_1_conn, dbg_neuron_1_u, dbg_neuron_1_v;  // Wadjet debug taps
    (* dont_touch = "true" *) neuron_izh #(
        .PORTS_CNT(2),
        .BIT_WIDTH(32),
        .FRAC_BITS(17)
    ) neuron_1 (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .port_i(signal_n1_i),
        .spike_o(spike_n1),                     // Debug Wadjet tap
        .dbg_conn_signal_o(dbg_neuron_1_conn),  // Debug Wadjet tap
        .dbg_u_o(dbg_neuron_1_u),               // Debug Wadjet tap
        .dbg_v_o(dbg_neuron_1_v)                // Debug Wadjet tap
    );

    logic signed [BIT_WIDTH-1:0] dbg_synapse_n0_n1_weight;                                          // Debug Wadjet tap
    logic signed [BIT_WIDTH-1:0] dbg_synapse_n0_n1_nt_x, dbg_synapse_n0_n1_nt_z, dbg_synapse_n0_n1_nt_q, dbg_synapse_n0_n1_nt_y;  // Debug Wadjet taps
    logic signed [BIT_WIDTH-1:0] dbg_synapse_n0_n1_trace_pre, dbg_synapse_n0_n1_trace_post;                   // Debug Wadjet taps
    (* dont_touch = "true" *) stp_stdp_synapse #(
        .SYN_BIT_WIDTH(32),
        .SYN_FRAC_BITS(17),
        .STP_BIT_WIDTH(32),
        .STP_FRAC_BITS(30),
        .STDP_BIT_WIDTH(32),
        .STDP_FRAC_BITS(20),
        .SCALING_FACTOR(32'h00280000) // 20 (Q15.17)
    ) synapse_n0_n1 (
        .clk_i(slow_clk),
        .rstn_i(rstn_i),
        .spike_pre_i(spike_n0),
        .spike_post_i(spike_n1),
        .signal_o(signal_n1_i[1]),
        .dbg_weight_o(dbg_synapse_n0_n1_weight),         // Debug Wadjet tap
        .dbg_nt_x_o(dbg_synapse_n0_n1_nt_x),             // Debug Wadjet tap
        .dbg_nt_z_o(dbg_synapse_n0_n1_nt_z),             // Debug Wadjet tap
        .dbg_nt_q_o(dbg_synapse_n0_n1_nt_q),             // Debug Wadjet tap
        .dbg_nt_y_o(dbg_synapse_n0_n1_nt_y),             // Debug Wadjet tap
        .dbg_trace_pre_o(dbg_synapse_n0_n1_trace_pre),   // Debug Wadjet tap
        .dbg_trace_post_o(dbg_synapse_n0_n1_trace_post)  // Debug Wadjet tap
    );

    /* =====================================================================
     *  SELECT UP TO 6 VALUES
     *  Width of channel N must equal PROBE_WIDTHS field N in wadjet_probe_cfg.
     * ===================================================================== */
    assign probe.value[0] = dbg_neuron_0_u;            //  32b : Soma_Izh u
    assign probe.value[1] = dbg_neuron_0_v;            //  32b : Soma_Izh v
    assign probe.value[2] = dbg_neuron_1_conn;         //  32b : Neuron_Izh input signal
    assign probe.value[3] = dbg_neuron_1_v;            //  32b : Neuron_Izh v
    assign probe.value[4] = dbg_synapse_n0_n1_nt_y;    //  32b : STP nt_y_o
    assign probe.value[5] = dbg_synapse_n0_n1_weight;  //  32b : STDP weight_o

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
