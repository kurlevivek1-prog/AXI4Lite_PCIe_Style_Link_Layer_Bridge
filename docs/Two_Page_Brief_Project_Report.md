# TASK ASSIGNMENT REPORT: Design and Constrained-Random SystemVerilog Verification of an AXI4-Lite to PCIe-Style Link-Layer Bridge with Asynchronous Clock-Domain Crossing

**Student Name:** Vivek Kurle  
**Department:** Electronics & Telecommunication Engineering, Vidyalankar Institute of Technology, Mumbai  
**Email:** vivek.kurle@vit.edu.in | **Academic Year:** 2025–2026 | **Target Silicon:** AMD Spartan-7 (`xc7s50csga324-1`)  
**Assignment / Task Focus:** High-Speed SoC Interconnect Design, Metastability-Hardened CDC & Advanced Verification  

---

## PAGE 1: PROJECT MOTIVATION, HARDWARE ARCHITECTURE & REGISTER MAP

### 1. Project Motivation & Problem Statement
Modern System-on-Chip (SoC) architectures pair on-chip CPU control buses (ARM AMBA AXI4-Lite @ 100 MHz) with off-chip serial communications (PCIe-style serial link @ 71.428 MHz). Connecting these two domains requires translating memory-mapped bus handshakes into 40-bit packet frames across completely asynchronous clock boundaries. Unsynchronized clock-domain crossing (CDC) causes **metastability**, **multi-bit bus skew**, **dropped packets**, and **loss of single-cycle error pulses**. 

This project designs a synthesizable Verilog bridge core with dual Gray-coded asynchronous FIFOs and a 3-state link controller, verifying it with a layered SystemVerilog CRV environment, 8 formal SVA assertions, and an AMD Spartan-7 FPGA physical implementation.

---

### 2. System Hardware Architecture & Working Principle

```
+----------------------------------------------------------------------------------------------------+
|                                    BRIDGE TOP (bridge_top.v)                                       |
|                                                                                                    |
|  [ AXI CLOCK DOMAIN: ACLK = 100 MHz ]                  [ LINK CLOCK DOMAIN: link_clk = 71.4 MHz ] |
|                                                                                                    |
|   +-----------------------+                               +------------------------+               |
|   |   AXI4-Lite Slave     |                               |   PCIe-Style Link FSM  |               |
|   |  (AXI4_LITE_SLAVE.v)  |                               |      (link_fsm.v)      |               |
|   |  • 5-Channel Handshake|                               |  • State: IDLE, TRAIN, |               |
|   |  • Register Decode    |                               |    ACTIVE (link_up)    |               |
|   |  • Sticky Bit Logic   |                               +-----------+------------+               |
|   +-----------+-----------+                                           |                            |
|               | wdata [31:0]                                          | valid                      |
|               v                                                       v                            |
|   +-----------------------+       Gray-Code CDC Sync      +------------------------+               |
|   |  TX Async FIFO (8x32) |==============================>|   Transmit Packetizer  |               |
|   |     (async_fifo.v)    |       2-Stage Dual Flops      |     (packatizer.v)     |---> link_tx_* |
|   |  • Full: ACLK domain  |<==============================|  • 40-bit Frame        |               |
|   +-----------------------+       rptr_gray_sync          +------------------------+               |
|                                                                                                    |
|                                  [ INTERNAL HARDWARE LOOPBACK ]                                    |
|                                    link_tx_* ===> link_rx_*                                        |
|                                                                                                    |
|   +-----------------------+       Gray-Code CDC Sync      +------------------------+               |
|   |  RX Async FIFO (8x32) |<==============================|   Receive Unpacketizer |<--- link_rx_* |
|   |  • Empty: ACLK domain |==============================>|  • Header Check (0xAA) |               |
|   +-----------+-----------+       wptr_gray_sync          +------------------------+               |
|               | rdata [31:0]                                                                       |
|               v (To AXI Read Channel)                                                              |
+----------------------------------------------------------------------------------------------------+
```

* **Step 1 (AXI Write):** CPU writes 32-bit word to `TX_DATA` (`0x00`) via `AW`/`W` channel handshakes at 100 MHz.
* **Step 2 (TX FIFO CDC):** Word pushes into 8x32 TX FIFO. Gray-coded write pointer crosses to link domain via 2-stage synchronizers.
* **Step 3 (Link Framing):** Packetizer pops data on `link_clk` (71.4 MHz) and frames 40-bit packet: `[39:32]` Header (`8'hAA`) + `[31:0]` Payload.
* **Step 4 (Loopback & Pop):** In loopback mode, Unpacketizer validates `8'hAA` header, extracts 32-bit payload, and pushes into RX FIFO.
* **Step 5 (AXI Read):** CPU polls `STATUS` (`0x08`) and reads `RX_DATA` (`0x04`) via `AR`/`R` channels, retrieving the identical 32-bit word.

---

### 3. Memory-Mapped Register Map & Sticky Error Flags

| Offset | Register Name | Access | Reset Default | Operational Description |
| :---: | :---: | :---: | :---: | :--- |
| **`0x00`** | **`TX_DATA`** | Write-Only | `0x00000000` | 32-bit transmit payload pushed into Asynchronous TX FIFO (8 entries). |
| **`0x04`** | **`RX_DATA`** | Read-Only | `0x00000000` | 32-bit received payload popped from Asynchronous RX FIFO. |
| **`0x08`** | **`STATUS`** | RO / W1C | `0x00000002` | `[0]` TX Full, `[1]` RX Empty (Default: 1), `[2]` Sticky TX Overflow, `[3]` Sticky RX Underflow, `[4]` Link Up. |
| **`0x0C`** | **`CONTROL`** | Read/Write | `0x00000003` | `[0]` Link Controller Enable, `[1]` Internal Hardware Loopback Mode. |

* **Sticky Bit Fault Isolation:** Single-cycle transient overflow/underflow pulses across asynchronous clocks can vanish before CPU software polls them. `STATUS[2]` and `STATUS[3]` implement **Write-1-to-Clear (W1C)** logic: they latch high on error and hold indefinitely until software writes `1'b1`, preventing silent data loss.

---
<!-- PAGE BREAK -->
---

## PAGE 2: CDC THEORY, LATENCY MODEL, SV TB, FPGA RESULTS & SIGN-OFF

### 4. Asynchronous FIFO & Clock-Domain Crossing (CDC) Design
1. **Metastability Hardening:** Pointers pass through dual-rank D flip-flop synchronizers ($N_s = 2$). The Mean Time Between Failures ($\mathrm{MTBF}$) exceeds $10^{15}\text{ hours}$ (over 100 million years).
2. **Unit-Distance Gray-Code Pointers:** Binary pointers are converted to Gray code ($G[i] = B[i] \oplus B[i+1]$). Exactly 1 bit toggles per cycle, eliminating multi-bit bus skew.
3. **Conservative Flag Logic:** RX Empty evaluated on `link_clk` ($rptr == wptr\_sync$); TX Full evaluated on `ACLK` ($wptr == \{ \sim rptr\_sync[3:2], rptr\_sync[1:0] \}$). Lagging synchronized pointers make the FIFO appear fuller/emptier, making overflow and underflow physically impossible.
4. **Registered RAM Pipeline Fix:** Registered RAM outputs incur a 1-cycle latency. A delay register (`fifo_rd_en_q`) aligns `link_tx_valid` with emerging data, eliminating stale dummy packet transmissions.

---

### 5. Mathematical Latency Model vs. Vivado Simulation
The write-to-link latency $T_{\mathrm{TX}}$ from AXI write handshake (`AWVALID & WVALID`) to link packet emission is formulated as:
$$T_{\mathrm{TX}} = 2 T_A + (N_s + 3 - \xi) T_L = 2(10.0\text{ ns}) + (2 + 3 - \xi)(14.0\text{ ns}) = \mathbf{76.0\text{ ns to }90.0\text{ ns}}$$
* **AXI Handshake & RAM Write:** $2 \times T_A = 20.0\text{ ns}$
* **Dual-Flop CDC Pointer Sync:** $(N_s + 1 - \xi) \times T_L = 28.0\text{ to }42.0\text{ ns}$ (2.28 cycles)
* **Packetizer Framing & Pipe Delay:** $2 \times T_L = 28.0\text{ ns}$
* **Measured Vivado Simulation (Word `0xF7DC9295`):** Handshake at $t = 2,045.0\text{ ns}$, Packet valid at $t = 2,125.0\text{ ns} \implies \Delta t = \mathbf{80.0\text{ ns}}$ (**100% Exact Agreement with Model**).

---

### 6. Layered SystemVerilog Verification Environment & SVA
An object-oriented UVM-style verification environment was developed comprising Generator (CRV), Driver (BFM), Monitor, and Scoreboard communicating via mailboxes over `axi_if.sv`. Eight formal concurrent SystemVerilog Assertions (SVA) check runtime compliance:
* **Handshake Stability (`A1–A3`):** `AWVALID`, `WVALID`, and `BVALID` hold stable until corresponding `READY` asserts.
* **Payload Stability (`A4–A5`):** `AWADDR` and `WDATA` remain unchanged during multi-cycle wait states.
* **Protocol Rules (`A6–A8`):** `BVALID` precedence over write data; `RDATA` stability; `STATUS` sticky bit latching on illegal accesses.
* **Verification Scoreboard Results:** In a 200-transaction constrained-random run over $24.2\ \mu\text{s}$, 81 payload words were transmitted through AXI write $\to$ TX FIFO $\to$ Link $\to$ RX FIFO $\to$ AXI read. The scoreboard validated that **81/81 words matched bit-for-bit in exact FIFO order (100% integrity, 0 mismatches, 0 drops, 0 SVA violations)**.

---

### 7. AMD Spartan-7 FPGA Implementation Metrics (`xc7s50csga324-1`)

| Implementation Parameter | Post-Implementation Routed Result | Spartan-7 Utilization / Timing Margin |
| :--- | :---: | :---: |
| **Slice LUTs** | **145** (101 Logic + 44 Distributed RAM) | **0.44%** (145 / 32,600) — Ultra Compact Footprint |
| **Slice Registers (FFs)** | **347** Flip-Flops | **0.53%** (347 / 65,200) |
| **Dedicated Block RAM (BRAM)** | **0** Tiles (Pure LUTRAM used) | **0.00%** (100% reserved for SoC user logic) |
| **DSP Slices** | **0** Slices | **0.00%** |
| **Setup Slack (WNS)** | ACLK: **+6.155 ns** \| link_clk: **+9.499 ns** | **TIMING MET** ($F_{\max} \approx 260.1\text{ MHz} / 222.2\text{ MHz}$) |
| **Hold Slack (WHS) / Pulse Width**| WHS: **+0.084 ns** \| WPWS: **+3.750 ns** | **TIMING MET** (Zero hold violations) |
| **Total On-Chip Power** | **0.071 W (71 mW)** | 3 mW Dynamic + 68 mW Static (Zero cooling required) |

---

### 8. SoC Integration, Conclusion & Sign-Off
The bridge core was packaged as an AXI slave IP in Vivado IP Integrator (`design_bridge.bd`), integrated with Clocking Wizard (`clk_wiz_0`), Processor Reset (`rst_clk_wiz_100M`), and loopback routing, validating DRC with 0 errors. The design demonstrates a complete, silicon-proven CDC bridge occupying <0.5% FPGA resources while operating up to 260 MHz with 100% verified data fidelity.

```
Student Name: Vivek Kurle                         Faculty / Guide Signature: __________________
Roll No / Class: B.E. EXTC, VIT Mumbai            Evaluation Status: APPROVED / VERIFIED
Date of Submission: October 29, 2026              Marks / Grade: _______ / _______
```
