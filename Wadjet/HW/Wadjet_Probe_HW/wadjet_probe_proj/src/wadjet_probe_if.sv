interface wadjet_probe_if #(
    parameter int MAX_WIDTH = 32,   // Width of one bus slot (>= widest selected signal)
    parameter int PORTS_CNT = 6     // Number of channels on the bus
)();

    logic signed [MAX_WIDTH-1:0] value [PORTS_CNT];

    modport source (output value);  // Write. Signalled by the monitored modules / top
    modport sink   (input  value);  // Read only. Consumed by the monitor

endinterface
