# About

## Units

**Ptah**: Project Builder ([How To Docs](./Ptah/docs))

**Sia**: Compute Unit

**Wadjet**: Debug Unit ([How To Docs](./Wadjet/docs))

**Thoth**: IO Unit

**Nets**: Predefined networks configurations

**Service**: Service HW modules

## Add changes to Git

Use [Ptah Project Builder](./Ptah/) to generate `.tcl` script and build the project. The project will use files from source directories, so the Git detects changes automatically.

Add new files to the source directories if you want to commit them to Git.

## More

See the `docs` directory to find out how to use project.

# TODO

## Repository

- [ ] Add Readme descriptions for every module in every unit

## Configurator script

- [ ] Add Configurator script to easily create Network with any topology.
- [ ] [Blocked] Provide a simple interface for connecting the UART module for data logging.

## Ptah

### `ptah.py` - Build Vivado project script

- [X] Input list of modules to generate tcl scripts. (SW)
- [X] Allow to chnge FPGA_PART. (SW)
- [X] Visualize dependency strcture. (SW)

## Sia

### /Sia/Soma_Izh_Simpl_HW

- [ ] Optimize the design

### /Sia/STDP_HW

- [ ] Optimize the design

### /Sia/STP_HW

- [ ] Optimize the design

### `/Sia/Soma_Izh_Simpl_HW` - Simplified version of Soma_Izh_HW

- [ ] Implement the hardware module. (HW)
- [ ] Find out how many neurons will fit on the chip (one-way connections) (Research)
  - [ ] [Blocked] Soma_Izh_HW
  - [ ] [Blocked] Soma_Izh_Simpl_HW

## Wadjet
- [X] Rate how often to send data from FPGA to PC. (Research)
  **RESULT:** Every tick of compute system
- [X] Flexible connection of the module to other modules. (HW)
  - [X] Connecting to single module.
  - [X] Connecting to multiple modules.
- [X] Add multi-producer support. (SW + HW)
- [X] Prepare data for transmission: Add Sync bits (4 bytes `0xAABBCCDD`). (SW + HW)s
- [X] Logging received data into the text file. (SW)
- [X] Charts plotter. (SW)
- [X] Make the Wadjet software more user‑friendly. Launch via File Explorer - no terminal required.
  **RESULT:** GUI with real-time plotting
- [ ] Improve GUI
- [ ] Add traces reproducer
- [ ] Add a flexible mode that allows the design to be run at a high frequency without trace collection and slows down at the “breakpoint” starting trace collection

## Thoth
- [ ] Implement signal reading from FPGA pin using Arduino. (SW + HW)
- [ ] Implement motor control using FPGA. (SW + HW)

## Nets
- [ ] Devise a useful network design based on available resources. (Research)
  **RESULT:** 3x3 pictures pattern recognition (10-Neurons)

## Other
- [X] Check the correctness of `clock_div`. Should it be implemented via `enable` bit? (Research) 
**RESULT:** Currently implementation is based on `BUFG` and `create_generated_clock`. Here `BUFG` is a global clock buffer used to drive the clock net after frequency division.
