# MultiMesh2D count MRP — godotengine/godot#121005

Minimal reproduction project for [godotengine/godot#121005](https://github.com/godotengine/godot/issues/121005):
on **PowerVR D-Series DXT** (Google Pixel 10 Pro XL, Android 16, OpenGL ES 3.2 build 25.1@6794074,
GL Compatibility renderer), a 2D MultiMesh draw is **invisible whenever the drawn instance count is
greater than 256 and not an exact power of two**. No GL errors, no warnings.

## What it does

One `MultiMeshInstance2D` (TRANSFORM_2D + instance colors + custom data + a trivial
`canvas_item` ShaderMaterial) is allocated and filled **once** — a static grid of 5120
colored quads covering the screen. The sweep then only changes `visible_instance_count`
through a list of counts, holds each for ~25 frames, reads the viewport back at known
instance centers, and prints one verdict per count:

```
[mrp] count  256: VISIBLE (64/64 sampled instance centers lit)
[mrp] count  257: BLACK (0/64 sampled instance centers lit)
```

The instance buffer is never mutated after startup and a generous `MultiMesh.custom_aabb`
is set, so the stale-cull-rect issue ([#119151](https://github.com/godotengine/godot/issues/119151))
cannot explain any of it — the only thing that changes between VISIBLE and BLACK is the count.

## Results

| platform | result |
|---|---|
| Desktop (NVIDIA, GL Compatibility **and** Forward+) | all 21 counts VISIBLE, exit 0 |
| Pixel 10 Pro XL (PowerVR DXT-48, GL Compatibility) | **every count >256 that is not a power of two is BLACK** — 257 / 300 / 511 / 513 / 735 / 1023 / 1025 / 1536 / 2047 / 2049 / 3072 / 4095 / 4097 / 5120; while 128 / 200 / 256 / 512 / 1024 / 2048 / 4096 stay VISIBLE. Deterministic across sweep loops. |

## How to run

Godot **4.6.x**.

**Desktop (control):**

```
godot res://main.tscn
```

Exits 0 if every count rendered, 1 if any went black. The sweep takes ~10 seconds.

**Android (reproduces on the affected device):**

```
godot --headless --import
godot --headless --export-debug "Android" build/mrp.apk
adb install -r build/mrp.apk
adb logcat -c && adb shell monkey -p com.example.mm2dcountmrp 1
adb logcat -s godot
```

On Android the sweep loops forever so you can also just watch the screen: the grid
visibly blinks off on the affected counts (the bottom label shows the current count and
verdict).

## Suspected mechanism

`RasterizerCanvasGLES3::_enable_attributes()` binds the per-item batch attributes
(locations 8–15) with `glVertexAttribDivisor(i, p_rate)` where `p_rate == instance_count`
for multimesh draws. Divisor = count keeps `floor(gl_InstanceID / divisor) == 0` so one
InstanceData record serves the whole draw — this driver appears to mishandle large
non-power-of-two divisor values, zeroing the per-item transform/modulate attributes so
the whole draw disappears. See the issue for details.

**App-level workaround:** keep the drawn count a power of two (pad with fully transparent
instances) or ≤256.
