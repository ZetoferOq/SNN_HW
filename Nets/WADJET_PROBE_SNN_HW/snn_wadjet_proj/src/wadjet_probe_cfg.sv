/*
 * wadjet_probe_cfg - NET-LOCAL configuration of the Wadjet probe.
 *
 * This package lives in the net (Nets/<...>_SNN_HW), not in Wadjet/HW/Wadjet_Probe_HW, so each net can select its own signals and widths.
 *
 * This is where the user selects which values to log (up to 6) and how wide each one is.
 * Nothing else has to change to point the probe at a different Sia module: edit PROBE_WIDTHS here and the wiring in snn_wadjet_probe.sv.
 *
 * Encoding of PROBE_WIDTHS:
 *   - one 8-bit field per channel, in bits;
 *   - channel 0 is the LEAST-significant field;
 *   - a width of 0 DISABLES the channel (its bytes are not transmitted).
 */
package wadjet_probe_cfg;

    /* Number of bus channels */
    localparam int PROBE_PORTS_CNT = 6;

    /* Bus slot width - must be >= the widest selected signal. */
    localparam int PROBE_MAX_WIDTH = 32;

    /* Bits per width field (do not change unless widths > 255 are needed). */
    localparam int PROBE_WIDTH_FIELD = 8;

    /* -------- SELECT THE VALUES HERE --------
     * Default: six 32-bit channels.
     * Examples:
     *   all 32-bit Q-format signals : {32,32,32,32,32,32}
     *   mix of widths               : ch0=24 (Q12.12), ch1=32, ch2=0 (off), ...
     *   two channels only           : {32,32,0,0,0,0}
     * Order in the literal: {ch5, ch4, ch3, ch2, ch1, ch0}.
     */
    localparam logic [PROBE_PORTS_CNT*PROBE_WIDTH_FIELD-1:0] PROBE_WIDTHS = {
        8'd32,  // ch5
        8'd32,  // ch4
        8'd32,  // ch3
        8'd32,  // ch2
        8'd32,  // ch1
        8'd32   // ch0
    };

endpackage
