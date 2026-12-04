# Wadjet_Probe_HW

Wadjet - reusable debug module. It provides a common probe bus and a UART streamer that sends the **full bit width** of up to **6 selected values** to the PC.

It is module-agnostic: it does not know anything about the Sia modules it is connected to.
It only reads `the wadjet_probe_if` bus and streams every enabled channel over UART, transmitting the full bit width of each value so that the PC can reconstruct the exact fixed-point value.

## Frame layout
Byte stream, LSB-first per byte:

`[sync: 4 bytes of SYNC_WORD]  [ch0 bytes]  [ch1 bytes] ... [chN bytes]`

- Channel i transmits ceil(width_i / 8) bytes, where width_i comes from the `WIDTHS` parameter (see `wadjet_probe_cfg.sv`). Disabled channels (width 0) contribute no bytes.
- Byte k of channel i is `value[i][8k +: 8]` (higher bytes carry the sign-extended high bits for widths > 8).
- A coherent snapshot of the whole bus is captured once per frame, so a frame always describes one tick.

## Triggering (`snap_req_i`)
- The monitor begins a frame only after a snapshot request is pending.
- `snap_req_i = 1'b1` (constant) -> free-running: one frame after another (used for standalone use / testbench).
- `snap_req_i =` a single-cycle pulse (in `clk_i` domain) per network tick -> exactly one frame per tick. Requests that arrive while a frame is being sent are latched and served when the frame completes.

## Clocking
- Run the monitor and the UART on a clock whose frequency is >= a few times BAUD (normally the fast system clock), and set CLK_FREQ accordingly.
- The monitored logic may run on a slower clock; its (stable) values are sampled when `snap_req_i` is asserted. Assert `snap_req_i` a couple of `clk_i` cycles after the slow-domain update so the bus is settled.

## Role in the project

- This module can be used for **nets** as a dependency (it is not a standalone design).
- A **net** (`Nets/<NAME>_HW`) instantiates the compute modules, wires the selected signals into the probe bus, owns the clock scheme and the XDC, and is the synthesis top. Nets that do not need debugging simply omit this dependency and run at full speed.
- The **selection config** (`wadjet_probe_cfg.sv`) and the **integration top** live in the **net**, not here - each net chooses its own signals.

## How a net uses it

- Place and adjust the `wadjet_probe_cfg.sv` file in the net src directory. 

- **Design .sv net top fiile**:

```systemverilog
// Example: Tick_Pulse_Sync trigger (see Wadjet/HW/Tick_Pulse_Sync_HW)
wire snap_req;  // 1-cycle pulse in the clk_i domain

tick_pulse_sync u_snap_sync (
    .clk_src_i(slow_clk),  // The slow tick
    .clk_dst_i(clk_i),     // The fast domain
    .rstn_i  (rstn_i),
    .pulse_o (snap_req)
);

// Wadjet probe
import wadjet_probe_cfg::*;

wadjet_probe_if #(
    .MAX_WIDTH(PROBE_MAX_WIDTH),
    .PORTS_CNT(PROBE_PORTS_CNT)
) probe ();

assign probe.value[0] = some_signal_0;
assign probe.value[1] = some_signal_1;
// ... up to probe.value[PROBE_PORTS_CNT-1]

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
```

See `Nets/WADJET_IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW` for a complete, working top (`snn.sv`).
