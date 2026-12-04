# Wadjet debug outputs (taps)

Wadjet observes a network by reading signals on the probe bus. To make a signal readable, the Sia/Thoth module that owns it exposes an **additive, output-only `dbg_*` port**. These ports:

- Do not change any existing port or behaviour;
- Are only meaningful when a net wires them into `wadjet_probe_if`;
- May be left unconnected (the tool reports a warning, nothing breaks).

> The **Q-format** column is not a property of the module. Each module is parameterised by `FRAC_BITS`; the format shown is the one used by the `WADJET_IN-1_IN3P-1_STP_STDP-1_GENS-2_SNN_HW` net. Always match `FRAC_BITS` to your net.

---

## Sia modules taps

### [Dendrite_HW](../../Sia/Dendrite_HW/dendrite_proj/src/dendrite.sv) (Sia/Dendrite_HW)

| Output   | Dir | Meaning                                                 | Format                            |
|----------|-----|---------------------------------------------------------|-----------------------------------|
| `port_o` | out | Saturating sum of `port_i[]` (the input signal of soma) | Same as for `neuron_izh` (Q15.17) |

No `dbg_` tap: `port_o` is the loggable value, surfaced by `neuron_izh` as `dbg_conn_signal_o`.

### [Soma_Izh_HW](../../Sia/Soma_Izh_HW/soma_izh_proj/src/soma_izh.sv) (Sia/Soma_Izh_HW)

| Output     | Dir | Meaning                                                                | Format                            |
|------------|-----|------------------------------------------------------------------------|-----------------------------------|
| `dbg_u_o`  | out | Recovery variable `u`                                                  | Same as for `neuron_izh` (Q15.17) |
| `dbg_v_o`  | out | Membrane potential `v`                                                 | Same as for `neuron_izh` (Q15.17) |
| `spike_o`  | out | Spike event (1 while `v >= V_PEAK`); a normal output, not a `dbg_` tap | -                                 |

### [Neuron_Izh_HW](../../Sia/Neuron_Izh_HW/neuron_izh_proj/src/neuron_izh.sv) (Sia/Neuron_Izh_HW)

| Output              | Dir | Meaning                             | Format   |
|---------------------|-----|-------------------------------------|----------|
| `dbg_conn_signal_o` | out | Forwarded from the inner `dendrite` | (Q15.17) |
| `dbg_u_o`           | out | Forwarded from the inner `soma_izh` | (Q15.17) |
| `dbg_v_o`           | out | Forwarded from the inner `soma_izh` | (Q15.17) |
| `spike_o`           | out | Neuron (inner `soma_izh`) spike out | -        |

### [STP_HW](../../Sia/STP_HW/stp_proj/src/stp.sv) (Sia/STP_HW)

| Output         | Dir | Meaning                                                                       | Format                                                    |
|----------------|-----|-------------------------------------------------------------------------------|-----------------------------------------------------------|
| `nt_y_o`       | out | Used/decayed resource `y` (the STP output used by the synapse); normal output | Specified in the `stp_stdp_synapse` module params (Q2.30) |
| `dbg_nt_x_o`   | out | Recovered resource `x`                                                        | Specified in the `stp_stdp_synapse` module params (Q2.30) |
| `dbg_nt_z_o`   | out | Auxiliary STP state `z`                                                       | Specified in the `stp_stdp_synapse` module params (Q2.30) |
| `dbg_nt_q_o`   | out | Facilitation variable `q`                                                     | Specified in the `stp_stdp_synapse` module params (Q2.30) |

### [STDP_HW](../../Sia/STDP_HW/stdp_proj/src/stdp.sv) (Sia/STDP_HW)

| Output             | Dir | Meaning                         | Format                                                     |
|--------------------|-----|---------------------------------|------------------------------------------------------------|
| `weight_o`         | out | Synaptic weight (normal output) | Specified in the `stp_stdp_synapse` module params (Q12.20) |
| `dbg_trace_pre_o`  | out | Pre-synaptic trace              | Specified in the `stp_stdp_synapse` module params (Q12.20) |
| `dbg_trace_post_o` | out | Post-synaptic trace             | Specified in the `stp_stdp_synapse` module params (Q12.20) |

### [STP_STDP_Synapse_HW](../../Sia/STP_STDP_Synapse_HW/stp_stdp_synapse_proj/src/stp_stdp_synapse.sv) (Sia/STP_STDP_Synapse_HW)

| Output             | Dir | Meaning                                          | Format |
|--------------------|-----|--------------------------------------------------|--------|
| `signal_o`         | out | Synapse output (normal output)                   | Q15.17 |
| `dbg_weight_o`     | out | STDP weight (from the inner `stdp`)              | Q12.20 |
| `dbg_nt_x_o`       | out | Forwarded from the inner `stp`                   | Q2.30  |
| `dbg_nt_z_o`       | out | Forwarded from the inner `stp`                   | Q2.30  |
| `dbg_nt_q_o`       | out | Forwarded from the inner `stp`                   | Q2.30  |
| `dbg_nt_y_o`       | out | Forwarded STP output `nt_y` (otherwise internal) | Q2.30  |
| `dbg_trace_pre_o`  | out | Forwarded from the inner `stdp`                  | Q12.20 |
| `dbg_trace_post_o` | out | Forwarded from the inner `stdp`                  | Q12.20 |


## Thoth modules taps

### [Signal_Generator_HW](../../Thoth/HW/Signal_Generator_HW/signal_generator_proj/src/signal_generator_const.sv) (Thoth/HW/Signal_Generator_HW)

| Output     | Dir | Meaning                         | Format |
|------------|-----|---------------------------------|--------|
| `signal_o` | out | Constant value; a normal output | Q15.17 |

---

## Passing taps through composite modules

A tap is only observable if it reaches the **net top**. Leaf modules expose it.
Composite modules must **forward** their leaf modules with an identical output port.

| Composite module   | Instantiates           | Forwards                                                                                                      |
|--------------------|------------------------|---------------------------------------------------------------------------------------------------------------|
| `neuron_izh`       | `dendrite`, `soma_izh` | `dbg_conn_signal_o`, `dbg_u_o`, `dbg_v_o`                                                                     |
| `stp_stdp_synapse` | `stp`, `stdp`          | `dbg_weight_o`, `dbg_nt_x_o`, `dbg_nt_z_o`, `dbg_nt_q_o`, `dbg_nt_y_o`, `dbg_trace_pre_o`, `dbg_trace_post_o` |


### Pattern to add a pass-through

Add output port(s) to the composite and connect them to the leaf:

```systemverilog
module neuron_izh #(...)(
    input  logic clk_i,
    input  logic rstn_i,
    input  logic signed [BIT_WIDTH-1:0] port_i [PORTS_CNT],
    output logic spike_o,
    output logic signed [BIT_WIDTH-1:0] dbg_conn_signal_o,
    // NEW debug taps forwarded from the internal soma:
    output logic signed [BIT_WIDTH-1:0] dbg_u_o,
    output logic signed [BIT_WIDTH-1:0] dbg_v_o
);
    ...
    soma_izh #(.BIT_WIDTH(BIT_WIDTH), .FRAC_BITS(FRAC_BITS)) soma (
        .clk_i(clk_i), .rstn_i(rstn_i),
        .signal_i(conn_signal), .spike_o(spike_o),
        .dbg_u_o(dbg_u_o),      // Forward
        .dbg_v_o(dbg_v_o)       // Forward
    );
endmodule
```

Then wire the new ports at the net top and add them to the `probe.value[]` selection (and to `CHANNELS` in `uart_rx.py`).

**Rules of thumb**

- Keep taps **output-only** and **additive** - never reuse or repurpose an existing port.
- A tap's width must match the probe slot (`PROBE_MAX_WIDTH`) and its `PROBE_WIDTHS` field; the Q-format is the *module's* `FRAC_BITS`, so decode with the right scale on the PC side.
- You can always leave a tap unconnected - it only produces a warning (and unused design will be optimized during the implementation).
