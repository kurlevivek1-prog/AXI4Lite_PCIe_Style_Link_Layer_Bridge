# AXI4-Lite to PCIe-Style Link-Layer Bridge with Asynchronous Clock-Domain Crossing

[![Language: Verilog](https://img.shields.io/badge/Language-Verilog%20HDL-blue.svg)](rtl/)
[![Language: SystemVerilog](https://img.shields.io/badge/Verification-SystemVerilog%20CRV%20%2B%20SVA-purple.svg)](tb/)
[![Tool: Vivado](https://img.shields.io/badge/EDA-AMD%20Vivado%202024%2F2025-red.svg)](constraints/)
[![Target: Spartan-7](https://img.shields.io/badge/FPGA-AMD%20Spartan--7%20(xc7s50)-green.svg)](reports/)
[![Timing: Closed](https://img.shields.io/badge/Timing-MET%20(WNS%20%2B6.155%20ns)-brightgreen.svg)](reports/timing_summary.rpt)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Author:** Vivek Sudam Kurle  
**Institution:** Department of Electronics & Telecommunication Engineering, Vidyalankar Institute of Technology, Mumbai  
**Email:** vivek.kurle@vit.edu.in | kurlevivek1@gmail.com  
**LinkedIn:** [linkedin.com/in/vivek-kurle-b045462b4](https://linkedin.com/in/vivek-kurle-b045462b4)  
**Target Paper:** *"Design and Constrained-Random SystemVerilog Verification of an AXI4-Lite to PCIe-Style Link-Layer Bridge with Asynchronous Clock-Domain Crossing"* (Submitted to IEEE Conference 2026)

---

## 1. Project Overview & Motivation

Heterogeneous System-on-Chip (SoC) platforms combine on-chip microprocessor register buses (such as **ARM AMBA AXI4-Lite @ 100 MHz**) with off-chip serial communications (such as **PCI Express serial links @ 71.428 MHz**). Connecting these distinct communication domains requires:
1. **Protocol Mismatch Translation:** Converting word-oriented, handshake-driven memory-mapped bus transactions (5 independent AXI channels) into stream-oriented, 40-bit packetized serial link frames.
2. **Clock-Domain Crossing (CDC) Safety:** Safely transferring multi-bit data across completely asynchronous, phase-independent clock boundaries without risking **metastability**, **multi-bit bus skew**, or **FIFO underflow/overflow**.

This repository contains the complete synthesizable **Verilog RTL**, **Layered SystemVerilog Testbench**, **SystemVerilog Assertions (SVA)**, **Closed-Form Latency Model**, and **AMD Spartan-7 FPGA Post-Implementation Reports**.

---

## 2. System Hardware Architecture

The core is partitioned into two physically isolated clock domains interconnected exclusively via dual asynchronous FIFOs and reset synchronizers:

<p align="center">
  <img src="images/architecture.png" alt="Hardware System Architecture" width="95%">
</p>

### End-to-End Data Flow:
1. **AXI Write Handshake:** The host CPU issues an AXI write to address `0x00` (`TX_DATA`). The AXI slave asserts `AWREADY` and `WREADY`, capturing the 32-bit payload on `ACLK` (100 MHz).
2. **TX Asynchronous FIFO Push:** The word is pushed into an 8-entry dual-clock FIFO. The write pointer is converted to Gray code and propagated into the link clock domain via 2-stage synchronizers.
3. **PCIe-Style Link Packet Framing:** Once the link FSM asserts `link_up`, the transmit packetizer pops the data on `link_clk` (71.428 MHz) and prepends an 8-bit header:  
   $$\text{Packet}[39:0] = \{ 8\text{'hAA}, \ \text{Payload}[31:0] \}$$  
   and asserts `link_tx_valid`.
4. **Internal Hardware Loopback:** In loopback mode (`CONTROL[1] = 1`), `link_tx_pkt` is routed directly to `link_rx_pkt`. The unpacketizer validates the `8'hAA` header, extracts the 32-bit payload, and pushes it into the RX Asynchronous FIFO.
5. **Reverse CDC & AXI Read:** The RX FIFO write pointer crosses back to the AXI domain. Software polls `STATUS[1]` (`RX_EMPTY`) and reads `0x04` (`RX_DATA`), popping the identical 32-bit word with 100% data fidelity.

---

## 3. Top-Level IP Core Pinout

<p align="center">
  <img src="images/bridge_top_pinout.png" alt="Top-Level IP Core Pinout" width="70%">
</p>

* **AXI4-Lite Slave Interface (100 MHz domain):** `ACLK`, `ARESETN`, `AWADDR[7:0]`, `AWVALID`, `AWREADY`, `WDATA[31:0]`, `WSTRB[3:0]`, `WVALID`, `WREADY`, `BRESP[1:0]`, `BVALID`, `BREADY`, `ARADDR[7:0]`, `ARVALID`, `ARREADY`, `RDATA[31:0]`, `RRESP[1:0]`, `RVALID`, `RREADY`.
* **Link-Layer Interface (71.4 MHz domain):** `link_clk`, `link_tx_valid`, `link_tx_pkt[39:0]`, `link_rx_valid`, `link_rx_pkt[39:0]`, `link_up_dbg`.

---

## 4. Memory-Mapped Register Map

The bridge exposes four 32-bit memory-mapped registers:

| Offset | Register Name | Access | Reset Default | Bitfield & Functional Description |
| :---: | :---: | :---: | :---: | :--- |
| **`0x00`** | **`TX_DATA`** | Write-Only | `0x00000000` | **`[31:0]` Payload Data:** Writing pushes a 32-bit word into the TX Asynchronous FIFO. |
| **`0x04`** | **`RX_DATA`** | Read-Only | `0x00000000` | **`[31:0]` Payload Data:** Reading pops the oldest 32-bit word from the RX Asynchronous FIFO. |
| **`0x08`** | **`STATUS`** | RO / W1C | `0x00000002` | **`[0]` TX_FULL** (RO): 1 = TX FIFO full.<br>**`[1]` RX_EMPTY** (RO): 1 = RX FIFO empty (Default: 1).<br>**`[2]` TX_OVERFLOW_STICKY** (W1C): Latches 1 if write attempted while TX Full.<br>**`[3]` RX_UNDERFLOW_STICKY** (W1C): Latches 1 if read attempted while RX Empty.<br>**`[4]` LINK_UP** (RO): 1 = Link FSM in ACTIVE state. |
| **`0x0C`** | **`CONTROL`** | Read/Write | `0x00000003` | **`[0]` LINK_ENABLE:** 1 = Enable link controller bring-up.<br>**`[1]` LOOPBACK_EN:** 1 = Internal hardware loopback enabled. |

### Write-1-to-Clear (W1C) Sticky Error Flags
Transient single-cycle overflow or underflow pulses in foreign clock domains can vanish before CPU software polls the status register. Bits `STATUS[2]` and `STATUS[3]` implement **Write-1-to-Clear (W1C)** sticky error logic: they latch high on violation and hold indefinitely until software writes `1'b1`, preventing silent data loss.

---

## 5. Clock-Domain Crossing (CDC) & Asynchronous FIFO

<p align="center">
  <img src="images/cdc_fifo_diagram.png" alt="Asynchronous FIFO CDC Architecture" width="95%">
</p>

1. **Metastability Hardening:** Pointers pass through dual-rank D flip-flop synchronizers ($N_s = 2$). The Mean Time Between Failures ($\text{MTBF}$) exceeds $10^{15}\text{ hours}$ (over 100 million years).
2. **Unit-Distance Gray-Code Pointers:** Binary pointers are converted to Gray code ($G[i] = B[i] \oplus B[i+1]$). Exactly 1 bit toggles per cycle, eliminating multi-bit bus skew.
3. **Pessimistic Flag Generation:**
   - **Empty Flag (link_clk):** `empty = (rptr_gray == wptr_gray_sync)`.
   - **Full Flag (ACLK):** `full = (wptr_gray == {~rptr_gray_sync[N:N-1], rptr_gray_sync[N-2:0]})`.
   - Synchronizer lag makes the FIFO appear *fuller* to the writer and *emptier* to the reader, guaranteeing that overflow and underflow are physically impossible.
4. **Registered RAM Output Timing Fix:** FIFO memory uses registered RAM outputs for high frequency. A 1-cycle pipeline delay register (`fifo_rd_en_q`) in the packetizer aligns `link_tx_valid` with emerging data, eliminating stale dummy packet transmissions.

---

## 6. PCIe-Style Link Controller (FSM)

<p align="center">
  <img src="images/link_fsm_state_diagram.png" alt="Link Controller FSM State Diagram" width="85%">
</p>

* **`IDLE` (`2'b00`):** Pointers flushed, `link_up = 0`. Waits for software to set `link_train_bit`.
* **`TRAINING` (`2'b01`):** Emits continuous `8'h55` training symbols (TS1) for 8 link clock cycles (`train_counter >= 7`).
* **`ACTIVE` (`2'b10`):** Asserts `link_up = 1`. Enables packetizer to pop TX FIFO and frame active `8'hAA` packets.
* **Reset Recovery:** Software reset (`reset_bit`) or dropping `link_train_bit` immediately forces the FSM back to `IDLE`.

---

## 7. Mathematical Latency Model vs. Waveform Verification

The write-to-link latency $T_{\mathrm{TX}}$ from AXI write handshake (`AWVALID & WVALID`) to link packet appearance (`link_tx_pkt`) is modeled analytically as:

$$T_{\mathrm{TX}} \approx 2 T_A + (N_s + 3 - \xi) T_L, \qquad 0 \le \xi < 1$$

Where:
* $T_A = 10.0\text{ ns}$ (AXI clock @ 100 MHz)
* $T_L = 14.0\text{ ns}$ (Link clock @ 71.428 MHz)
* $N_s = 2$ (Synchronizer stages)
* $\xi \in [0, 1)$ (Clock phase offset)
* **Theoretical Delay Bound:** **$76.0\text{ ns to }90.0\text{ ns}$**

<p align="center">
  <img src="images/latency_timeline.png" alt="Latency Timeline Breakdown" width="95%">
</p>

<p align="center">
  <img src="images/waveform_first_word.png" alt="Vivado Simulation Waveform Trace" width="95%">
</p>

* **Simulation Measurement (First Word `0xF7DC9295`):**
  * Write Handshake Event: $t = 2,045.0\text{ ns}$
  * Packet Emission Event: $t = 2,125.0\text{ ns}$
  * Measured Delay: $\Delta t = 2,125.0\text{ ns} - 2,045.0\text{ ns} = \mathbf{80.0\text{ ns}}$ (**100% Exact Agreement**).

---

## 8. Layered SystemVerilog Verification Architecture & SVA

<p align="center">
  <img src="images/tb_architecture.png" alt="Layered SV Testbench Architecture" width="95%">
</p>

### Verification Hierarchy:
* **`axi_trans`:** Transaction object modeling addresses, data payloads, and random backpressures.
* **`axi_if.sv`:** Interface encapsulating all 5 channels with clocking blocks and modports.
* **`generator.sv`:** Constrained-random stimulus engine with weighted requests (50% write, 30% read, 20% status).
* **`driver.sv` & `monitor.sv`:** BFM driving cycle-accurate handshakes and passive monitor capturing completions.
* **`scoreboard.sv`:** Self-checking golden reference queue verifying in-order bit-for-bit data matching.

### SystemVerilog Assertions (SVA) Matrix:
| Assertion | Checked Property | Formal SVA Expression | Status |
| :---: | :--- | :--- | :---: |
| **`A1`** | Write Address Handshake Hold | `property (AWVALID && !AWREADY \|=> AWVALID && $stable(AWADDR));` | **PASS** |
| **`A2`** | Write Data Handshake Hold | `property (WVALID && !WREADY \|=> WVALID && $stable(WDATA));` | **PASS** |
| **`A3`** | Write Response Hold | `property (BVALID && !BREADY \|=> BVALID && $stable(BRESP));` | **PASS** |
| **`A4`** | Read Address Handshake Hold | `property (ARVALID && !ARREADY \|=> ARVALID && $stable(ARADDR));` | **PASS** |
| **`A5`** | Read Data Handshake Hold | `property (RVALID && !RREADY \|=> RVALID && $stable(RDATA));` | **PASS** |
| **`A6`** | Write Response Precedence | `property (BVALID \|-> $past(AWVALID && AWREADY) \|\| $past(WVALID && WREADY));` | **PASS** |
| **`A7`** | Sticky TX Overflow Latching | `property ((write_to_0x00 && tx_full) \|=> status[2] == 1'b1);` | **PASS** |
| **`A8`** | Sticky RX Underflow Latching | `property ((read_from_0x04 && rx_empty) \|=> status[3] == 1'b1);` | **PASS** |

### Verification Scoreboard Results:
* **Total Transactions:** 200 randomized memory-mapped requests over $24.2\ \mu\text{s}$.
* **Data Words Checked:** **81 payload words** written through bridge and read back via loopback.
* **Data Integrity:** **81/81 words matched bit-for-bit in exact order (100% pass)**.
* **Mismatches / Dropped Packets:** **0**.
* **SVA Assertion Violations:** **0**.

---

## 9. AMD Spartan-7 FPGA Post-Implementation Results

Synthesized, placed, and routed using **AMD Vivado 2024.1 / 2025.2** targeting **`xc7s50csga324-1`**:

| Parameter / Resource | Routed Result | Spartan-7 Utilization / Margin | Status |
| :--- | :---: | :---: | :---: |
| **Slice LUTs** | **145** (101 Logic + 44 Distributed RAM) | **0.44%** (145 / 32,600) | **Ultra-Compact** |
| **Slice Registers (FFs)** | **347** Flip-Flops | **0.53%** (347 / 65,200) | **Ultra-Compact** |
| **Block RAM (BRAM)** | **0** Tiles (Pure LUTRAM used) | **0.00%** (100% saved for user logic) | **Zero Overhead** |
| **DSP Slices** | **0** Slices | **0.00%** | **Zero Overhead** |
| **Worst Negative Slack (WNS)** | ACLK (100 MHz): **+6.155 ns** | $F_{\max} \approx 260.1\text{ MHz}$ | **TIMING MET** |
| **Worst Negative Slack (WNS)** | link_clk (71.4 MHz): **+9.499 ns** | $F_{\max} \approx 222.2\text{ MHz}$ | **TIMING MET** |
| **Worst Hold Slack (WHS)** | Synchronous paths: **+0.084 ns** | Zero hold violations | **TIMING MET** |
| **Pulse Width Slack (WPWS)** | Clock buffers: **+3.750 ns** | Clean pulse width margins | **TIMING MET** |
| **Total On-Chip Power** | **0.071 W (71 mW)** | 3 mW Dynamic + 68 mW Static | **Low Power** |

---

## 10. Vivado IP Integrator SoC Block Design

<p align="center">
  <img src="images/vivado_block_design.png" alt="Vivado Block Design" width="95%">
</p>

* **`clk_wiz_0` (Clocking Wizard MMCM):** Derives 100 MHz ACLK and 71.428 MHz link_clk from a single 100 MHz oscillator input.
* **`rst_clk_wiz_100M` (Processor System Reset):** Distributes synchronized active-low resets.
* **Hardware Loopback Wires:** `link_tx_valid` $\to$ `link_rx_valid` and `link_tx_pkt[39:0]` $\to$ `link_rx_pkt[39:0]`.
* **External Interface:** 5-channel AXI port (`interface_aximm_0`) exported for connection to ARM Cortex or MicroBlaze. Block Design DRC passed with **0 errors and 0 warnings**.

---

## 11. Repository Structure

```
.
├── rtl/                        # Synthesizable Verilog RTL Core
│   ├── bridge_top.v            # Top-level bridge core & reset synchronizer
│   ├── AXI4_LITE_SLAVE.v       # 5-channel AXI slave & memory-mapped register file
│   ├── async_fifo.v            # Dual-clock FIFO with Gray pointers & 2-stage sync
│   ├── link_fsm.v              # PCIe-style 3-state link controller (8-cycle training)
│   └── packatizer.v            # 40-bit packetizer & unpacketizer with pipe delay fix
├── tb/                         # Verification Testbenches
│   ├── bridge_sv_tb_fixed.sv   # Layered SystemVerilog Testbench (CRV, SVA, Scoreboard)
│   ├── tb_bridge_top.v         # Directed Verilog Testbench (31 self-checking tests)
│   ├── async_fifo_tb.v         # Standalone dual-clock FIFO testbench
│   └── AXI4_LITE_SLAVE_tb.v    # AXI slave bus testbench
├── constraints/                # Timing & Physical Constraints
│   └── bridge_clocks.xdc       # ACLK (10 ns) & link_clk (14 ns) clock groups
├── bd/                         # Vivado IP Integrator Block Design
│   └── design_bridge.bd        # SoC block design with MMCM, Reset & Loopback
├── reports/                    # Post-Implementation Vivado Reports
│   ├── timing_summary.rpt      # STA setup/hold slack report (WNS +6.155 ns)
│   ├── utilization.rpt         # Resource utilization (145 LUTs, 347 FFs, 0 BRAM)
│   └── power.rpt               # Vector-based power report (71 mW)
├── images/                     # High-Resolution Architectural & Waveform Diagrams
│   ├── architecture.png        # System architecture diagram
│   ├── cdc_fifo_diagram.png    # Async FIFO & CDC detailed block diagram
│   ├── link_fsm_state_diagram.png # 3-state link controller FSM diagram
│   ├── tb_architecture.png     # Layered SV testbench architecture
│   ├── bridge_top_pinout.png   # IP core pinout diagram
│   ├── vivado_block_design.png # Vivado IP Integrator schematic
│   ├── waveform_first_word.png # Simulation waveform trace (80 ns delay)
│   └── latency_timeline.png    # Analytical latency timeline diagram
├── docs/                       # Reports & Presentations
│   ├── Two_Page_Brief_Project_Report.md # 2-page technical brief (Markdown)
│   ├── Two_Page_Brief_Project_Report.docx # 2-page brief report (Word)
│   ├── Project_Report_AXI_PCIe_Bridge.docx # Master technical report (Word)
│   ├── standard_poster_axi_pcie_bridge.pptx # 36"x24" conference poster
│   └── poster_axi_pcie_bridge.pptx # 48"x36" conference poster
├── .gitignore                  # Git ignore rules for EDA/Vivado temporary files
└── README.md                   # This document
```

---

## 12. How to Run Simulation & Synthesis

### Running SystemVerilog Simulation in Vivado (XSim):
```powershell
# Open Vivado Tcl Shell
vivado -mode tcl

# Read RTL and SV Testbench
read_verilog -sv ./tb/bridge_sv_tb_fixed.sv
read_verilog ./rtl/bridge_top.v ./rtl/AXI4_LITE_SLAVE.v ./rtl/async_fifo.v ./rtl/link_fsm.v ./rtl/packatizer.v

# Elaborate and Run Simulation
xelab -top tb_sv_top -s sim_tb
xsim sim_tb -runall
```

### Running Out-of-Context Synthesis & Implementation:
```powershell
# Create project and add constraints
read_verilog [glob ./rtl/*.v]
read_xdc ./constraints/bridge_clocks.xdc

# Run Synthesis and Implementation
synth_design -top bridge_top -part xc7s50csga324-1 -mode out_of_context
opt_design
place_design
route_design

# Generate Reports
report_timing_summary -file ./reports/timing_summary.rpt
report_utilization -file ./reports/utilization.rpt
report_power -file ./reports/power.rpt
```

---

## 13. Citation & Contact

If you use this bridge design or verification suite in your research or projects, please cite:

```bibtex
@inproceedings{kurle2026axi_pcie_bridge,
  author    = {Vivek Kurle},
  title     = {Design and Constrained-Random SystemVerilog Verification of an AXI4-Lite to PCIe-Style Link-Layer Bridge with Asynchronous Clock-Domain Crossing},
  booktitle = {IEEE Conference on VLSI Systems and Advanced SoC Verification},
  year      = {2026}
}
```

---

## License
This project is licensed under the **MIT License** — see the [LICENSE](LICENSE) file for details.
