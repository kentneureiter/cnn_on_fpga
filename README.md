"""
golden_export.py - run in Colab (or locally) AFTER train.py has produced cnn_mnist.pt.

Does four things:
  1. Converts every weight and bias to integers (8-bit weights, 32-bit biases).
  2. Picks the ReLU shift S and measures the INTEGER model's accuracy on all 10,000 test images.
     This integer model is the golden reference: it does exactly the math the Verilog does.
  3. Writes all .mem files for $readmemh (weights, biases, 10 demo images).
  4. Writes golden intermediate outputs for one image, so the testbench can check
     the conv, pool, and FC layers number by number.

Everything goes into the folder fpga_mem/ (and fpga_mem.zip for download).

Memory layouts (the Verilog addressing must match these exactly):
  conv1_weights.mem   72 x 8-bit signed    addr = f*9 + kr*3 + kc
  conv1_bias.mem       8 x 32-bit signed   addr = f
  fc_weights.mem   13520 x 8-bit signed    addr = o*1352 + k,  k = f*169 + r*13 + c
  fc_bias.mem         10 x 32-bit signed   addr = o
  test_images.mem   7840 x 8-bit unsigned  addr = img*784 + r*28 + c  (img i is a digit i)
  golden_conv_out.mem  5408 x 8-bit        addr = f*676 + r*26 + c   (after ReLU + shift)
  golden_pool_out.mem  1352 x 8-bit        addr = f*169 + r*13 + c
  golden_scores.mem      10 x 32-bit signed
"""

import os
import shutil

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

MODEL_PATH = "cnn_mnist.pt"
OUT_DIR = "fpga_mem"
GOLDEN_IMG = 0        # which demo image gets golden intermediate files (0 = the digit-0 image)
CALIB_IMAGES = 1000   # training images used to pick the shift S
VAL_IMAGES = 2000     # training images used to compare candidate shifts


# ---------- Integer model: this is exactly what the hardware computes ----------

def quantize_weights(w):
    """Symmetric 8-bit: the largest |weight| maps to 127."""
    scale = np.abs(w).max() / 127.0
    q = np.clip(np.round(w / scale), -127, 127).astype(np.int64)
    return q, scale


def conv_acc(x, w1_q, b1_q):
    """x: (N, 28, 28) pixels 0..255 -> (N, 8, 26, 26) 32-bit accumulators (bias included)."""
    win = sliding_window_view(x, (3, 3), axis=(1, 2))          # (N, 26, 26, 3, 3)
    acc = np.einsum("nrcij,fij->nfrc", win, w1_q)
    return acc + b1_q[None, :, None, None]


def relu_shift(acc, S):
    """Negative -> 0, otherwise shift right by S and clamp to 255."""
    return np.where(acc < 0, 0, np.minimum(acc >> S, 255))


def maxpool(a):
    """(N, 8, 26, 26) -> (N, 8, 13, 13), max of each 2x2 block."""
    n = a.shape[0]
    return a.reshape(n, 8, 13, 2, 13, 2).max(axis=(3, 5))


def fc_scores(pooled, w2_q, b2_q):
    """(N, 8, 13, 13) -> (N, 10). Flatten order is filter, row, col (same as PyTorch)."""
    flat = pooled.reshape(pooled.shape[0], -1)
    return flat @ w2_q.T + b2_q


def argmax_first(scores):
    """Index of the largest score; ties go to the lowest index.
    Hardware equivalent: scan 0..9 and only replace the best on a strictly greater score."""
    return scores.argmax(axis=1)


# ---------- .mem file helpers ----------

def to_hex(value, bits):
    """Two's-complement hex, e.g. -3 at 8 bits -> 'FD'."""
    return f"{int(value) & ((1 << bits) - 1):0{bits // 4}X}"


def write_mem(path, values, bits):
    with open(path, "w") as f:
        for v in np.asarray(values).reshape(-1):
            f.write(to_hex(v, bits) + "\n")


def read_mem(path, bits, signed):
    """Reads a .mem file, including one written by Verilog $writememh
    (skips // comments, @address lines, and blank lines)."""
    vals = []
    with open(path) as f:
        for line in f:
            line = line.split("//")[0].strip()
            if not line or line.startswith("@"):
                continue
            for tok in line.split():
                v = int(tok, 16)
                if signed and v >= (1 << (bits - 1)):
                    v -= 1 << bits
                vals.append(v)
    return np.array(vals, dtype=np.int64)


def compare_mem(sim_path, golden_path, bits=8, signed=False, show=10):
    """Use after simulation: compare a $writememh dump against a golden file."""
    sim = read_mem(sim_path, bits, signed)
    gold = read_mem(golden_path, bits, signed)
    if len(sim) != len(gold):
        print(f"LENGTH MISMATCH: sim has {len(sim)} values, golden has {len(gold)}")
    n = min(len(sim), len(gold))
    bad = np.nonzero(sim[:n] != gold[:n])[0]
    if len(bad) == 0:
        print(f"MATCH: all {n} values identical")
    else:
        print(f"{len(bad)} mismatches out of {n}. First few:")
        for i in bad[:show]:
            print(f"  addr {i}: sim {sim[i]}  golden {gold[i]}")
    return len(bad) == 0


# ---------- Main ----------

def main():
    import torch
    from torchvision import datasets

    state = torch.load(MODEL_PATH, map_location="cpu")
    w1 = state["conv1.weight"].numpy()[:, 0]     # (8, 3, 3)
    b1 = state["conv1.bias"].numpy()             # (8,)
    w2 = state["fc.weight"].numpy()              # (10, 1352)
    b2 = state["fc.bias"].numpy()                # (10,)

    # Raw 0..255 pixels, exactly what the FPGA stores
    train = datasets.MNIST("data", train=True, download=True)
    test = datasets.MNIST("data", train=False, download=True)
    x_train = train.data.numpy().astype(np.int64)
    y_train = train.targets.numpy()
    x_test = test.data.numpy().astype(np.int64)
    y_test = test.targets.numpy()

    # Conv layer: input pixel p means p/255, so the accumulator scale is w_scale/255
    w1_q, s_w1 = quantize_weights(w1)
    s_acc1 = s_w1 / 255.0
    b1_q = np.round(b1 / s_acc1).astype(np.int64)

    # FC weights (the FC bias depends on S, so it is computed per candidate)
    w2_q, s_w2 = quantize_weights(w2)

    def fc_bias(S):
        s_in = s_acc1 * (2 ** S)      # what one step of a pooled value means
        return np.round(b2 / (s_w2 * s_in)).astype(np.int64)

    def predict(x, S, chunk=1000):
        b2_q = fc_bias(S)
        out = []
        for i in range(0, len(x), chunk):
            a = relu_shift(conv_acc(x[i:i + chunk], w1_q, b1_q), S)
            out.append(argmax_first(fc_scores(maxpool(a), w2_q, b2_q)))
        return np.concatenate(out)

    # Pick S: start where 99.9% of positive conv outputs fit in 8 bits, then try neighbors
    calib = conv_acc(x_train[:CALIB_IMAGES], w1_q, b1_q)
    peak = np.percentile(calib[calib > 0], 99.9)
    S0 = max(0, int(np.ceil(np.log2(peak / 255.0))))
    val_x, val_y = x_train[-VAL_IMAGES:], y_train[-VAL_IMAGES:]
    print("Choosing ReLU shift S (accuracy on held-out training images):")
    results = {}
    for S in range(max(0, S0 - 2), S0 + 3):
        results[S] = (predict(val_x, S) == val_y).mean() * 100
        print(f"  S = {S:2d}: {results[S]:.2f}%")
    S = max(results, key=results.get)
    b2_q = fc_bias(S)
    print(f"Using S = {S}")

    # Sanity checks: everything must fit the hardware's 32-bit registers
    assert np.abs(b1_q).max() < 2 ** 31 and np.abs(b2_q).max() < 2 ** 31, "bias too large for 32 bits"
    worst_fc = 1352 * 255 * 127 + np.abs(b2_q).max()
    assert worst_fc < 2 ** 31, "FC accumulator could overflow 32 bits"

    # Integer model accuracy on the full test set: the number the hardware should reproduce
    test_acc = (predict(x_test, S) == y_test).mean() * 100
    print(f"Integer (hardware) model test accuracy: {test_acc:.2f}%")

    # Demo images: the first test image of each digit, so switch value i shows digit i
    demo_idx = [int(np.nonzero(y_test == d)[0][0]) for d in range(10)]
    demo_x = x_test[demo_idx]
    demo_conv = relu_shift(conv_acc(demo_x, w1_q, b1_q), S)
    demo_pool = maxpool(demo_conv)
    demo_scores = fc_scores(demo_pool, w2_q, b2_q)
    demo_pred = argmax_first(demo_scores)

    # Write everything
    os.makedirs(OUT_DIR, exist_ok=True)
    write_mem(f"{OUT_DIR}/conv1_weights.mem", w1_q, 8)
    write_mem(f"{OUT_DIR}/conv1_bias.mem", b1_q, 32)
    write_mem(f"{OUT_DIR}/fc_weights.mem", w2_q, 8)
    write_mem(f"{OUT_DIR}/fc_bias.mem", b2_q, 32)
    write_mem(f"{OUT_DIR}/test_images.mem", demo_x, 8)
    g = GOLDEN_IMG
    write_mem(f"{OUT_DIR}/golden_conv_out.mem", demo_conv[g], 8)
    write_mem(f"{OUT_DIR}/golden_pool_out.mem", demo_pool[g], 8)
    write_mem(f"{OUT_DIR}/golden_scores.mem", demo_scores[g], 32)

    with open(f"{OUT_DIR}/params.txt", "w") as f:
        f.write(f"RELU_SHIFT S = {S}\n")
        f.write(f"conv weight scale = {s_w1:.6e}\n")
        f.write(f"fc weight scale = {s_w2:.6e}\n")
        f.write(f"integer model test accuracy = {test_acc:.2f}%\n\n")
        f.write("demo image (switch value) | MNIST index | true label | predicted\n")
        for i in range(10):
            f.write(f"{i:25d} | {demo_idx[i]:11d} | {i:10d} | {int(demo_pred[i]):9d}\n")
        f.write(f"\ngolden files are for demo image {g}; its FC scores: {demo_scores[g].tolist()}\n")

    print(open(f"{OUT_DIR}/params.txt").read())

    shutil.make_archive(OUT_DIR, "zip", OUT_DIR)
    try:
        from google.colab import files
        files.download(f"{OUT_DIR}.zip")
    except ImportError:
        print(f"Wrote {OUT_DIR}/ and {OUT_DIR}.zip")


if __name__ == "__main__":
    main()
