# tick_pulse_sync

A tiny helper that lets a **slow clock domain** tell a **fast clock domain** "one tick has happened" - safely, with a single short pulse.

---

## The problem it solves

Debug net run two clocks:
- **slow** clock (`slow_clk`, the network tick, 100 Hz);
- **fast** clock (`clk_i`, 100 MHz, which also clocks the UART).

The fast side needs to send one UART frame per network tick (exactly once per slow tick).

You cannot just wire a slow signal straight into fast logic. The two clocks are unrelated, and a signal from one can be changing exactly when the other samples it, giving a random ("metastable") result. You also must not miss a tick or see the same tick twice.

`tick_pulse_sync` takes care of all of that.

## What it does

Every time the slow clock completes one period, the `tick_pulse_sync` produces **one single-cycle pulse** on the fast side (1 pulse per slow tick - never 0, never 2). Each pulse is exactly **1 fast-clock wide**, so it can be used as a clean one-shot trigger (enable signal).

![clk_scheme](./media/clk.png)

## How it works

1. On the slow side, a flip-flop toggles once per slow clock period.
2. That one toggle is passed into the fast domain through a 2-stage synchronizer (two flip-flops in a row). This is the standard safe way to move a single bit between unrelated clocks.
3. The synchronized value is edge-detected (`current ^ previous`), which produces the 1-cycle pulse.

The synchronizer flip-flops are marked `(* ASYNC_REG = "TRUE" *)` so the tool places them close together and does not optimize them away - this is what makes the crossing reliable (and silences Vivado's CDC warning).

---

## Ports

| Port        | Direction | Domain | Meaning                                      |
|-------------|-----------|--------|----------------------------------------------|
| `clk_src_i` | in        | slow   | The clock whose period you want to detect    |
| `clk_dst_i` | in        | fast   | The clock domain where the pulse is produced |
| `rstn_i`    | in        | both   | Asynchronous reset, active low               |
| `pulse_o`   | out       | fast   | One 1-cycle pulse per `clk_src_i` period     |

## How to use it

**Design .sv fiile**:
```systemverilog
wire snap_req;  // 1-cycle pulse in the clk_i domain

tick_pulse_sync u_snap_sync (
    .clk_src_i(slow_clk),  // The slow tick
    .clk_dst_i(clk_i),     // The fast domain
    .rstn_i  (rstn_i),
    .pulse_o (snap_req)
);
```

**Constraints .xdc file**:

```tcl
set_clock_groups -asynchronous -group [get_clocks clk_i] -group [get_clocks slow_clk]
```

Then use `snap_req` as a one-shot trigger in the `clk_i` domain (Example: The net with Wadjet debig unit feeds it to `wadjet_uart_probe.snap_req_i` to start one frame per tick).

## Limitations / rules

- **`clk_src_i` must be slower than `clk_dst_i`.** The fast side must be able to see every slow toggle; otherwise ticks could be missed (Here: 100 Hz vs 100 MHz, so it is very safe).
- One pulse is produced **per `clk_src_i` period**, not per rising edge of some other event.
- Because the two clocks are unrelated, the pulse is **not instantly** aligned to the slow edge - it appears a couple of `clk_dst_i` cycles later, once the value has safely crossed.
- The two clock domains should still be declared asynchronous in the XDC (see constraints .xdc file above).
