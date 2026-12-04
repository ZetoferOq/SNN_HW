module wadjet_uart_probe #(
    parameter int          PORTS_CNT   = 6,
    parameter int          MSG_WIDTH   = 32,  // Bus slot width (matches the interface)
    parameter int          CLK_FREQ    = 100000000,
    parameter int          BAUD        = 115200,
    parameter bit          SYNC_EN     = 1'b1,
    parameter logic [31:0] SYNC_WORD   = 32'hAABBCCDD,
    parameter int          WIDTH_FIELD = 8,
    parameter logic [PORTS_CNT*WIDTH_FIELD-1:0] WIDTHS = '0
)(
    input  logic          clk_i,
    input  logic          rstn_i,
    input  logic          snap_req_i,  // Request a snapshot - start a frame
    wadjet_probe_if.sink  probe_i,
    output logic          tx_o,
    output logic          busy_o
);
    localparam int FRAME_OVERHEAD = SYNC_EN ? 4 : 0;

    /* Coherent per-frame snapshot of the bus */
    logic [MSG_WIDTH-1:0] snap [PORTS_CNT];

    logic [7:0] data_byte;
    logic       tx_start;
    logic       tx_busy;

    uart_tx8 #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD    (BAUD)
    ) u_tx8 (
        .clk_i      (clk_i),
        .rstn_i     (rstn_i),
        .data8_i    (data_byte),
        .tx8_start_i(tx_start),
        .tx_o       (tx_o),
        .tx8_busy_o (tx_busy)
    );

    function automatic int width_of(input int i);
        width_of = int'(WIDTHS[i*WIDTH_FIELD +: WIDTH_FIELD]);
    endfunction

    function automatic int nbytes_of(input int i);
        nbytes_of = (width_of(i) + 7) / 8;     // 0 for a disabled channel
    endfunction

    function automatic int total_bytes();
        int t;
        t = FRAME_OVERHEAD;
        for (int i = 0; i < PORTS_CNT; i++)
            t += nbytes_of(i);
        total_bytes = t;
    endfunction

    /* Constant absolute byte offset (sync first, then channels) of channel i */
    function automatic int byte_off(input int i);
        int t;
        t = FRAME_OVERHEAD;
        for (int k = 0; k < i; k++)
            t += nbytes_of(k);
        byte_off = t;
    endfunction

    /* Total frame length in bytes (elaboration constant) */
    localparam int TOTAL_BYTES = total_bytes();

    /* Flat frame image. Every channel is placed with CONSTANT part-selects, so
     * building `frame` is pure wiring and selecting a byte is one small mux.
     */
    logic [TOTAL_BYTES*8-1:0] frame;

    generate
        if (SYNC_EN) begin : g_sync
            assign frame[FRAME_OVERHEAD*8-1:0] = SYNC_WORD[FRAME_OVERHEAD*8-1:0];
        end
        for (genvar i = 0; i < PORTS_CNT; i++) begin : g_ch
            if (nbytes_of(i) > 0) begin : g_place
                localparam int NB = nbytes_of(i);
                assign frame[(byte_off(i)+NB)*8-1 : byte_off(i)*8] = snap[i][NB*8-1:0];
            end
        end
    endgenerate

    typedef enum logic [2:0] {
        ST_WAIT_REQ,
        ST_SNAPSHOT,
        ST_LOAD,
        ST_START,
        ST_WAIT_ACCEPT,
        ST_WAIT_DONE,
        ST_NEXT
    } state_t;

    state_t state;
    logic [$clog2(TOTAL_BYTES+1)-1:0] pos;
    logic   req_pending;

    always_ff @(posedge clk_i or negedge rstn_i) begin
        if (!rstn_i) begin
            state       <= ST_WAIT_REQ;
            pos         <= 0;
            tx_start    <= 1'b0;
            data_byte   <= 8'h0;
            busy_o      <= 1'b0;
            req_pending <= 1'b0;
        end else begin
            /* Latch snapshot requests. Clear when a snapshot is taken */
            if (snap_req_i)
                req_pending <= 1'b1;
            else if (state == ST_SNAPSHOT)
                req_pending <= 1'b0;

            case (state)

                ST_WAIT_REQ: begin
                    if (req_pending)
                        state <= ST_SNAPSHOT;
                end

                ST_SNAPSHOT: begin
                    for (int k = 0; k < PORTS_CNT; k++)
                        snap[k] <= probe_i.value[k];
                    pos    <= 0;
                    busy_o <= 1'b1;
                    state  <= ST_LOAD;
                end

                ST_LOAD: begin
                    data_byte <= frame[8*pos +: 8];
                    state     <= ST_START;
                end

                ST_START: begin
                    tx_start <= 1'b1;
                    state    <= ST_WAIT_ACCEPT;
                end

                ST_WAIT_ACCEPT: begin
                    if (tx_busy) begin
                        tx_start <= 1'b0;
                        state    <= ST_WAIT_DONE;
                    end
                end

                ST_WAIT_DONE: begin
                    if (!tx_busy)
                        state <= ST_NEXT;
                end

                ST_NEXT: begin
                    if (pos + 1 >= total_bytes()) begin
                        pos    <= 0;
                        busy_o <= 1'b0;
                        state  <= ST_WAIT_REQ;
                    end else begin
                        pos   <= pos + 1;
                        state <= ST_LOAD;
                    end
                end

                default: state <= ST_WAIT_REQ;

            endcase
        end
    end

endmodule
