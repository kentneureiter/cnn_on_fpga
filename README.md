# CNN on an FPGA

A convolutional neural network (CNN) that recognizes handwritten digits, built from scratch in Verilog and running on a Digilent **Basys 3** board (Xilinx Artix-7). The network is trained in Python, and the FPGA runs the trained network with no computer attached: you select a digit image, press a button, and the prediction appears on the 7-segment display about 1.5 ms later.

**Authors:** Shiven & Kent · ECE 128, Lehigh University, Fall 2026

| | |
|---|---|
| **Board** | Digilent Basys 3 (Artix-7 `xc7a35tcpg236-1`), 100 MHz clock |
| **Dataset** | MNIST handwritten digits (28×28 grayscale) |
| **Network** | Conv (8 filters, 3×3) → ReLU → Max pool 2×2 → Fully connected (1,352 → 10) |
| **Accuracy** | 97.58% on the 10,000 MNIST test images, using 8-bit integer weights |
| **Speed** | 147,396 clock cycles ≈ **1.47 ms per image** |
| **Size** | 11% of the FPGA's logic, 9% of its block RAM (the CNN alone) |
| **Power** | ≈ 0.12 W for the whole design (Vivado estimate) |

---

## Contents

- [Why put a CNN on an FPGA?](#why-put-a-cnn-on-an-fpga)
- [What is a CNN?](#what-is-a-cnn)
- [System overview](#system-overview)
- [Step 1: training the network (Python)](#step-1-training-the-network-python)
- [Step 2: the hardware (Verilog)](#step-2-the-hardware-verilog)
- [Step 3: verification](#step-3-verification)
- [Using the board](#using-the-board)
- [Results](#results)
- [Building and running](#building-and-running)
- [Repository layout](#repository-layout)
- [Reflection and future work](#reflection-and-future-work)

---

## Why put a CNN on an FPGA?

CNNs are the standard tool for recognizing images. They power things like Face ID and photo search, and they learn features like edges and curves on their own instead of being told what to look for.

Normally they run on CPUs or GPUs, which are general-purpose, power-hungry, and need a full computer around them. More and more devices need to run AI **at the edge**: on a drone, a camera, or a sensor, where there's no room for a GPU, no reliable internet, and a tight power budget.

An FPGA lets us build a **custom circuit made only for our network**:

- **Predictable speed:** about 1.5 ms per image, every time.
- **Low power:** about a tenth of a watt for the whole design.
- **Standalone:** no laptop or cloud once the board is programmed.

This project is a small, complete version of that workflow: train a model in software, shrink it to integer math, build hardware that runs it, and prove the hardware matches the software exactly.

---

## What is a CNN?

A CNN is a pattern recognizer for images. It works in three stages:

1. **Find patterns (convolution).** Small 3×3 grids of numbers called *filters* slide across the image. Each filter responds to one kind of feature, such as a horizontal edge, a vertical stroke, or a curve, and produces a *feature map* showing where that feature appears.
2. **Summarize (pooling).** Each feature map is shrunk by keeping only the strongest response in every 2×2 block, so "there's a curve near the top" survives without caring about the exact pixel.
3. **Decide (fully connected).** Every possible answer (digits 0 to 9) gets a score by weighing all that evidence. The highest score wins.

A basic neural network treats every pixel separately. A CNN looks at small neighborhoods of pixels and reuses the same filter everywhere in the image, which is why it needs far fewer weights and handles images so well. None of the filters or scoring weights are designed by hand: the network learns them during training.

---

## System overview

```mermaid
flowchart LR
    subgraph BOARD["top_board: Basys 3"]
        direction LR
        IN["Input sync<br/>+ debounce<br/>sw, btnC, btnU"]
        subgraph CNN["cnn_top"]
            direction LR
            ROM["image_rom<br/>10 test digits"] --> CONV["conv_layer<br/>8 filters, 3×3"]
            CONV --> FMAP[("fmap_ram<br/>8 × 26×26")]
            FMAP --> POOL["pool_layer<br/>2×2 max"]
            POOL --> PRAM[("pool_ram<br/>8 × 13×13")]
            PRAM --> FC["fc_layer<br/>1,352 → 10"]
            FC --> AM["argmax"]
            CW[("conv weights<br/>72 + 8 biases")] --> CONV
            FW[("FC weights<br/>13,520 + 10 biases")] --> FC
            CTRL{{"Controller FSM"}} -.start / done.-> CONV
            CTRL -.start / done.-> POOL
            CTRL -.start / done.-> FC
        end
        IN -->|img_sel| ROM
        IN -->|classify| CTRL
        AM -->|digit| SEG["7-segment<br/>display"]
        CTRL -->|busy, done| LED["LEDs"]
    end

```

The weights and demo images come from training in Python (see [Step 1](#step-1-training-the-network-python)) and are built into the ROMs when Vivado synthesizes the design. On the board, the image moves left to right through the layers. Each layer writes its full output into a small RAM, and the next layer reads from that RAM. A controller starts each layer when the previous one reports that it's done.

| Stage | Input | Output | Cycles |
|---|---|---|---|
| `conv_layer` | 28×28 image | 8 feature maps, 26×26 (5,408 values) | 108,162 |
| `pool_layer` | 8 × 26×26 | 8 × 13×13 (1,352 values) | 12,169 |
| `fc_layer` + `argmax` | 1,352 values | 10 scores → 1 digit | 27,062 |
| **Total** | | | **147,396 ≈ 1.47 ms** |

---

## Step 1: training the network (Python)

```mermaid
flowchart LR
    A["MNIST<br/>60,000 training images<br/>10,000 test images"] --> B["Train in PyTorch<br/>5 epochs"]
    B --> C["Float model<br/>97.55%"]
    C --> D["Quantize<br/>weights → 8-bit<br/>biases → 32-bit"]
    D --> E["Integer golden model<br/>97.58%"]
    E --> F[".mem files for Vivado"]
    E --> G["Golden outputs<br/>for testbenches"]
```

### Dataset

[MNIST](https://en.wikipedia.org/wiki/MNIST_database) contains 60,000 training images and 10,000 test images of handwritten digits. Each is 28×28 grayscale and labeled with its correct digit (the *ground truth*). The network learns only from the training set; the test set measures accuracy on digits it has never seen.

### Model

The PyTorch model matches the hardware exactly, layer for layer:

```
Conv2d(1 → 8, 3×3, no padding)  →  ReLU  →  MaxPool 2×2  →  Flatten  →  Linear(1,352 → 10)
```

That's 72 conv weights, 13,520 fully connected weights, and 18 biases. There's no padding, batch normalization, or input normalization, because the hardware doesn't do those steps.

### Training

Training is a loop over batches of 64 images:

1. **Guess:** run the images through the network to get 10 scores each.
2. **Measure the error:** cross-entropy loss compares the scores with the true labels.
3. **Assign blame:** backpropagation works out which direction to nudge each weight.
4. **Adjust:** the Adam optimizer moves every weight a small step in that direction.

After 5 passes over the training set (a couple of minutes on a laptop CPU), the model reaches **97.55%** test accuracy.

### Quantization: from decimals to integers

Floating-point math is expensive in hardware, so the trained weights are converted to integers:

- **Weights → 8-bit signed integers** (−127 to 127). Each layer's weights are scaled so its largest weight becomes 127, then rounded.
- **Biases → 32-bit signed integers**, scaled to match the accumulator they're added to.
- **ReLU shift `S = 9`:** after each conv output, the 32-bit result is divided by 512 (a right shift by 9) to fit back into 8 bits. The value 9 was chosen by testing several shifts and keeping the most accurate.

The integer-only model scores **97.58%** on the test set, so converting to hardware-friendly math cost no accuracy.

### Outputs

The export script writes plain hex text files that Verilog loads with `$readmemh`:

| File | Contents | Used by |
|---|---|---|
| `conv1_weights.mem` | 72 × 8-bit signed | `conv_layer` |
| `conv1_bias.mem` | 8 × 32-bit signed | `conv_layer` |
| `fc_weights.mem` | 13,520 × 8-bit signed | `fc_layer` |
| `fc_bias.mem` | 10 × 32-bit signed | `fc_layer` |
| `test_images.mem` | 10 demo images (one of each digit), 784 bytes each | `image_rom` |
| `golden_conv_out.mem` | Expected conv output for image 0 | `conv_layer_tb` |
| `golden_pool_out.mem` | Expected pool output for image 0 | `pool_layer_tb` |
| `golden_scores.mem` | Expected 10 scores for image 0 | `fc_layer_tb` |
| `params.txt` | Shift value, accuracy, expected prediction for each demo image | reference |

---

## Step 2: the hardware (Verilog)

### Design principles

- **One multiply-accumulate (MAC) unit per layer.** Each layer computes one product per step and reuses the same multiplier for every output. This keeps the design small, at the cost of speed.
- **Every memory has a one-cycle read.** All RAMs and ROMs are read on the clock edge, so data arrives one cycle after its address. This is what lets Vivado place them in on-chip block RAM, and it's why every layer's state machine has a separate READ step.
- **A RAM between every pair of layers.** Each layer fills its output RAM completely before the next starts. This makes every layer testable on its own.
- **A start/done handshake.** Every layer has a one-cycle `start` input and a `done` output that stays high until the next start.
- **Number formats.** Pixels and activations are unsigned 8-bit (0 to 255), weights are signed 8-bit, and biases and accumulators are signed 32-bit. Activations are multiplied as `{1'b0, value} * weight` so negative weights stay negative.

### Memory layouts

The address formulas below match the order PyTorch flattens its tensors in, so the exported weights line up with the hardware without any reordering.

| Memory | Size | Address |
|---|---|---|
| `image_rom` | 7,840 × 8-bit | `img × 784 + row × 28 + col` |
| conv weights | 72 × 8-bit | `filter × 9 + kr × 3 + kc` |
| `fmap_ram` | 5,408 × 8-bit | `filter × 676 + row × 26 + col` |
| `pool_ram` | 1,352 × 8-bit | `filter × 169 + row × 13 + col` |
| FC weights | 13,520 × 8-bit | `digit × 1,352 + k` |

### Convolutional layer: `conv_layer.v`

Each of the 8 filters is a 3×3 grid of learned weights. The filter slides across all 26 × 26 positions of the image. At each position:

```
output = ReLU( bias + Σ pixel × weight ) >> 9,  capped at 255
```

The nested loops of the math become five counters (filter, output row, output column, kernel row, kernel column), and a state machine steps through them:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> IDLE
    IDLE --> INIT: start
    INIT --> READ: acc = bias
    READ --> MAC: addresses sent
    MAC --> READ: next of 9 products
    MAC --> WRITE: 9th product added
    WRITE --> INIT: next output position
    WRITE --> DONE: last of 5,408 outputs
    DONE --> INIT: start
```

| State | What it does | Cycles |
|---|---|---|
| INIT | Load the filter's bias into the accumulator | 1 |
| READ | Send the pixel and weight addresses; memory answers next cycle | 1 |
| MAC | `acc += pixel × weight`, then move to the next window position | 1 |
| WRITE | ReLU, shift right by 9, cap at 255, store in `fmap_ram` | 1 |

Each output takes **1 + 9 × 2 + 1 = 20 cycles**, so all 5,408 outputs take 108,162 cycles (1.08 ms).

**ReLU and the shift** turn the 32-bit sum into an 8-bit value for the next layer:

| Accumulator | After ReLU | After ÷512 | Stored |
|---|---|---|---|
| 51,200 (strong match) | 51,200 | 100 | 100 |
| −3,000 (no match) | 0 | 0 | 0 |
| 200,000 (very strong match) | 200,000 | 390 | 255 (capped) |

### Pooling layer: `pool_layer.v`

Reads the 8 feature maps from `fmap_ram` and keeps the largest value in each 2×2 block, shrinking each map from 26×26 to 13×13. That's 4× less data (5,408 → 1,352). Each output takes READ → COMPARE × 4 → WRITE, 9 cycles, for 12,169 cycles total (about 0.12 ms). Results go to `pool_ram`.

### Fully connected layer: `fc_layer.v` and `argmax.v`

Each of the 1,352 pooled values answers a question like *"how strongly did pattern f appear in region (r, c)?"* Every digit has its own 1,352 weights saying how much each piece of evidence counts for it (positive) or against it (negative):

```
score[digit] = bias[digit] + Σ  pooled[k] × weight[digit][k]     (k = 0 … 1,351)
```

This uses the same INIT → READ/MAC → output pattern as the conv layer, once per digit: 10 × 2,706 = 27,062 cycles. Each finished score is passed to `argmax`, which keeps the highest. On a tie it keeps the lower digit, the same rule as Python's `argmax`.

For demo image 0, the hardware computes a score of **47,161** for digit 0, and every other digit's score is negative.

### Controller: `cnn_top.v`

`cnn_top` connects all the modules above and runs a small controller that steps through the layers:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> IDLE
    IDLE --> START_CONV: classify
    START_CONV --> WAIT_CONV
    WAIT_CONV --> START_POOL: conv done
    START_POOL --> WAIT_POOL
    WAIT_POOL --> START_FC: pool done
    START_FC --> WAIT_FC
    WAIT_FC --> DONE: fc done, digit latched
    DONE --> START_CONV: classify
```

Each START state pulses one layer's `start` for a single cycle. The WAIT state that follows only checks `done` from the next cycle on. That matters because each layer's `done` is still high from the previous run, and checking it immediately would skip the layer on the second image. The controller also latches the image number when classification starts, so moving a switch mid-run can't corrupt the result.

### Board wrapper: `top_board.v`

`top_board` connects `cnn_top` to the Basys 3:

- **Switches and buttons** pass through two flip-flops (synchronizers) so their timing can't upset the 100 MHz logic. The classify button is debounced (10 ms) into a single one-cycle pulse.
- **Reset** is synchronized too, and the design resets itself on power-up.
- **The 7-segment driver** lights one digit at a time, about 380 times per second, so all four appear on at once.

---

## Step 3: verification

Every layer was tested on its own, then the full chain, then the board wrapper. Each testbench compares the hardware against values from the Python integer model, so a passing test means the hardware is **bit-exact**: every value matches, not just the final answer.

```mermaid
flowchart LR
    G["Python integer model"] --> GC["golden_conv_out.mem"]
    G --> GP["golden_pool_out.mem"]
    G --> GS["golden_scores.mem"]
    G --> PT["params.txt<br/>expected predictions"]
    GC --> T1["conv_layer_tb<br/>5,408 values"]
    GP --> T2["pool_layer_tb<br/>1,352 values"]
    GS --> T3["fc_layer_tb<br/>10 scores + digit"]
    PT --> T4["cnn_top_tb<br/>all 10 images"]
    PT --> T5["top_board_tb<br/>buttons + display"]
```

Because each layer's input comes from a golden file, not from the previous layer, the pool and FC layers could be built and tested in parallel, before the conv layer was even connected.

| Testbench | What it checks | Result |
|---|---|---|
| `image_rom_tb` | Prints all 10 stored digits as ASCII art | Digits 0 to 9 visible |
| `conv_layer_tb` | All 5,408 conv outputs vs. `golden_conv_out.mem` | PASS, 108,162 cycles |
| `pool_layer_tb` | All 1,352 pooled values vs. `golden_pool_out.mem` | PASS, 12,169 cycles |
| `fc_layer_tb` | All 10 scores vs. `golden_scores.mem`, plus argmax | PASS, 27,062 cycles |
| `cnn_top_tb` | All 10 demo images through the full chain | PASS, 147,396 cycles each |
| `top_board_tb` | Button presses → what the 7-segment display shows | PASS |

The full-chain test includes the model's two mistakes (demo image 3 is predicted as 8, and image 5 as 6). The hardware reproduces those mistakes exactly, which shows it matches the trained model and isn't just getting lucky.

---

## Using the board

| Control | Function |
|---|---|
| `sw[3:0]` | Select demo image 0 to 9 (values 10 to 15 show `E`) |
| `btnC` (center) | Classify the selected image |
| `btnU` (up) | Reset |
| 7-segment, left digit | Selected image number |
| 7-segment, right digit | Predicted digit (`-` before the first run) |
| `led[0]` | Busy (the CNN is running) |
| `led[1]` | Done (a prediction is showing) |

Expected predictions for the 10 demo images (from `params.txt`):

| Switch value | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 |
|---|---|---|---|---|---|---|---|---|---|---|
| Prediction | 0 | 1 | 2 | **8** | 4 | **6** | 6 | 7 | 8 | 9 |

---

## Results

### Resource use (Vivado, after implementation)

| Resource | CNN (`cnn_top`) | Available | Share |
|---|---|---|---|
| LUTs | 2,296 | 20,800 | 11% |
| Flip-flops | 236 | 41,600 | < 1% |
| Block RAM tiles | 4.5 | 50 | 9% |
| DSP slices | 0 | 90 | 0% |

- **The whole network fits in about a tenth of a small, inexpensive FPGA**, leaving plenty of room to make it faster or larger.
- **Memory dominates.** The RAMs between layers use most of the block RAM, while the conv and pool logic is small (212 and 70 LUTs).
- **No DSP slices are used.** Vivado built the small 8-bit multipliers out of ordinary logic instead.
- **Lesson learned:** the FC layer accounts for 1,903 of the CNN's 2,296 LUTs, because Vivado stored its 13,520 weights in logic instead of block RAM. Moving them into a separate ROM module, the way `image_rom` is written, should cut the CNN's logic by roughly 4×.

### Power (Vivado estimate)

About **0.116 W** total: 0.044 W of that is the circuit switching, and 0.072 W is the chip's baseline static power. At 1.47 ms per image, that's well under a millijoule per classification. (Vivado reports this estimate's confidence as low, because it was made without simulation activity data.)

---

## Building and running

### Requirements

- Vivado (developed with 2025.2; also built in 2023.1). The free edition supports the Artix-7.
- A Digilent Basys 3 board.
- Python 3 with PyTorch and NumPy, only if you want to retrain. Google Colab works.

### Simulate

1. Create an RTL project for part `xc7a35tcpg236-1`.
2. Add the `.v` design files as design sources, and the `*_tb.v` files as simulation sources.
3. Add every `.mem` file from `weightsbias/`.
4. Under **Simulation Sources**, right-click a testbench (for example `cnn_top_tb`) and choose **Set as Top**.
5. Run Behavioral Simulation, then **Run All**. These simulations run for milliseconds of simulated time, much longer than Vivado's default of 1 µs. To make Run All the default, set **Settings → Simulation → `xsim.simulate.runtime`** to `-all`.
6. Read the PASS/FAIL result in the Tcl Console.

### Program the board

1. Add the constraints file (pin assignments) as a constraints source.
2. Set **`top_board`** as the top module under Design Sources.
3. Run **Generate Bitstream**. Synthesis and implementation run automatically.
4. Connect the Basys 3 over micro-USB with the power switch on, open **Hardware Manager → Open Target → Auto Connect**, right-click `xc7a35t_0`, and choose **Program Device**.

If Hardware Manager shows `localhost (0)`, Vivado can't see the board: check the power switch, use a data-capable micro-USB cable, and make sure Vivado's cable drivers are installed.

### Retrain (optional)

1. Run `python/train.py` to train the model and save `cnn_mnist.pt`.
2. Run `python/golden_export.py` (in the same folder as `cnn_mnist.pt`) to quantize, measure the integer model's accuracy, and write all the `.mem` files and `params.txt`.
3. Copy the new `.mem` files into `weightsbias/`. If the ReLU shift in `params.txt` changes, update the `S` parameter where `conv_layer` is instantiated in `cnn_top.v`.

---

## Repository layout

```
├── top_board.v          Basys 3 wrapper: switches, buttons, 7-segment display, LEDs
├── cnn_top.v            The full CNN plus the layer controller
├── image_rom.v          10 demo images
├── conv_layer.v         3×3 convolution, 8 filters, ReLU + shift
├── fmap_ram.v           Feature map RAM (conv → pool)
├── pool_layer.v         2×2 max pooling
├── pool_ram.v           Pooled value RAM (pool → FC)
├── fc_layer.v           Fully connected layer, 1,352 → 10
├── argmax.v             Picks the highest score
├── *_tb.v               Testbenches, one per module plus full-chain and board tests
├── pinassignment        Basys 3 constraints (XDC)
├── python/
│   ├── train.py         Trains the CNN on MNIST in PyTorch
│   └── golden_export.py Quantizes, checks integer accuracy, writes the .mem and golden files
└── weightsbias/         Exported weights, demo images, golden files, params.txt
```

---

## Reflection and future work

**What worked well**

- Building a bit-exact Python model first. Every bug showed up as a specific mismatched value in a specific filter, row, and column, instead of just "the wrong digit."
- Giving every layer the same start/done interface and its own RAM, which let the layers be built and tested separately.

**Biggest challenges**

- Off-by-one-cycle timing around memory reads, which is why every state machine has a READ state.
- Signed arithmetic: mixing unsigned pixels with signed weights silently turns negative weights into large positive numbers unless the pixel is explicitly extended.
- Tool behavior: the FC weights landing in logic instead of block RAM, and simulation's default 1 µs run time.

**With more time**

- Move the FC weights into block RAM, as described in [Results](#results).
- Overlap memory reads with multiplies, so each MAC takes one cycle instead of two (about 2× faster).
- Use several multipliers in parallel, for example one per filter or one per digit, for roughly 8 to 10× more speed.
- Add a second conv layer, or train with shifted and rotated digits, so the network handles messier handwriting.
