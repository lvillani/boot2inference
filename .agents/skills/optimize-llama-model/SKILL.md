---
name: optimize-llama-model
description: Optimize a llama.cpp model preset on the boot2inference target with short- and long-context benchmarks.
disable-model-invocation: true
---

# Optimize a llama model on the target

Read `AGENTS.md` and `README.md` first. Use the hardware facts there. Do not probe the
local machine. The target has an `integration` snapshot of this repo. Source edits reach
it only after the user builds and flashes a new ISO.

## Process

1. **Read the preset and its constraints.** Read `packages/llama-models.nix`,
   `hosts/boot2inference/configuration.nix`, and the comments for the model. Record the
   fixed requirements: `ctx-size = 131072`, the VRAM ceiling, RAM, quality rules,
   backend, KV type, and projector location. Done when you can state the baseline
   settings and the rules that a candidate must not break.

2. **Connect and measure the baseline.** Use `script/ssh`. Stop `llama-cpp.service`
   before controlled runs. Give each temporary server a unique port and kill it by saved
   PID. Restore the service when done. Record one **short/long pair** for the current
   preset: short-context throughput, near-128K prompt processing and generation, VRAM
   after load, and VRAM after the long request. Check both binary versions. Done when
   the baseline short/long pair and both VRAM numbers are recorded.

3. **Use the correct benchmark tool for each question.** Use `llama-bench` for parameter
   sweeps and `llama-server` plus `/completion` `timings` for the real preset. For long
   context, use a prompt near `ctx-size` so the full KV cache is allocated. A short
   `llama-bench` run does not prove that a preset fits at 128K. Count long prompts with
   `llama-tokenize`. Build the JSON body with `jq -Rs`. Use `cache_prompt: false`,
   `ignore_eos: true`, and a fixed seed for stable runs. Done when every candidate has a
   short/long pair and a VRAM check, not one short run.

4. **Screen changes in this order.**
   - **Backend:** Compare Vulkan and ROCm. Check the versions and the projector support
     first. Read `docs/research/rocm-vs-vulkan-rdna4.md`. A faster text run is not
     usable when the backend cannot load the projector.
   - **Core knobs:** Sweep `ubatch-size` at `pp512`, `pp2048`, and `pp8192`, then
     confirm the winner at long context. Check `batch-size`, `threads`, `flash-attn`,
     and `cache-type-k/v`. Record the VRAM cost at 128K.
   - **Fit and quality trades:** Test `f16` and `q8_0` KV, `repack`, and optional
     offloads. Keep the required recall level and the fixed context. State the VRAM cost
     of each trade.
   - **Speculative decoding:** Test the drafter off, on the CPU, on part of the GPU, and
     on all GPU layers. Test fitting `n-max` values. Use a different KV type only as an
     explicit fit trade. Drop the drafter if it loses speed.
   - **Environment flags:** Screen Vulkan flags only after the preset knobs. Keep a flag
     only when it wins again on the short/long pair. Done when each candidate has a
     clear win or a recorded rejection reason.

5. **Confirm the winner like the service.** Start the real `llama-server` with the
   service defaults, including the default `--fit on`, the 128K context, and the
   projector. Check VRAM against the card total and the working margin from the preset
   notes. Check the log for fit warnings, changed offload values, and errors. Send the
   short and long requests. Done when the exact preset loads below the VRAM ceiling and
   beats or matches the baseline short/long pair.

6. **Record, format, and commit.** Update the preset keys and the benchmark comment
   beside that model in `packages/llama-models.nix`. Record short and long results, VRAM
   at load and after the long prompt, rejected options, and the reason for each chosen
   value. Run `nix fmt`. Commit with Conventional Commits, for example `perf: tune
   <model> for llama.cpp <version>`. Done when `nix fmt` makes no change and the commit
   contains only the preset and its notes. Give the user the build command
   (`script/build`). Do not build or flash for them.

## Reference

### Target facts

- Take all hardware facts from `README.md` and the config. The target GPU has `16304
MiB` usable VRAM. Prior notes use about `15.5 GiB` as the working ceiling.
- Check the installed binary versions with `llama-bench --version` and `llama-bench-rocm
--version`. In this branch, Vulkan was llama.cpp 1.2.0 and the ROCm rdna-boosts build
  was 1.1.1. They can support different projectors and options.
- Under load, the target GPU reaches maximum memory clock and about `220 W`. Token
  generation is close to the memory bandwidth limit. Focus on fit, batching, and bytes
  moved per token before GPU clock settings.
- A server allocates KV VRAM for the full `ctx-size` at load. Measure both VRAM after
  load and VRAM after a near-128K prompt.
- Keep the fixed context and quality rules from `AGENTS.md` and the preset comments.
  Report any VRAM cost when you trade a setting.

### VRAM and speed math

- A larger quant adds the weight size difference to VRAM. Token generation slows roughly
  by the ratio of the weight sizes. Compare the extra weights against free VRAM after
  the long prompt, not against the card total.
- KV cache size scales with context, layer count, KV heads, head size, and cache type.
  Use the measured free VRAM and the required margin.
- `q8_0` KV often saves about half of the KV VRAM. It can lower long-context recall and
  does not always raise speed. Test both contexts before you propose it.
- With `--fit on`, an unset argument can change. Set the preset values explicitly and
  test the exact preset with service defaults.

### Lessons from prior target runs

- For a fully GPU-offloaded dense model, `threads` and `ubatch-size` have small effects.
  `ubatch-size` mostly raises prompt processing. Confirm the gain at long context and
  check its VRAM cost.
- On this target, ROCm was slower than Vulkan for prompt processing and generation. A
  new model can still differ, so measure both.
- A speculative drafter can lose speed even when the draft fits and acceptance is
  nonzero. Low acceptance and large verify batches cost more than the gain. Test offload
  and `n-max` before you keep it.
- `llama-bench` with default context does not show the VRAM behavior at 128K. A
  near-128K server request can add VRAM after load.
- GPU environment toggles and `repack` usually gave no gain over defaults. Keep defaults
  unless a toggle wins repeatably.

### Target pitfalls

- `pkill -f "llama-server.*--port ..."` inside an SSH command can match and kill its own
  shell. Put cleanup in a script file or kill the saved PID.
- `amdgpu_top --json` can loop. Read `/sys/class/drm/card*/device/mem_info_vram_used`
  for VRAM.
- The target has no `python3`, `bc`, or `strings`. It has `bash`, `curl`, `jq`, `awk`,
  `llama-tokenize`, and `timeout`. Use local Python for GGUF metadata. Copy only the
  first few MB with `head -c` and parse it locally.
- Do not load a multi-GB GGUF into the agent. Use `ls -l`, `stat`, and `head -c` slices.
- `llama-bench` table columns change when options add columns. Parse JSON or CSV, or
  match full table lines. Do not hardcode column numbers.
- In `llama-bench`, `-p` tests prompt processing, `-n` tests generation, and `-d` fills
  depth before the test. It does not allocate the service's 128K context unless you make
  it do so.
- The ISO is stateless, and the service router loads models on demand. Restore
  `llama-cpp.service` after benchmarks. Remove temporary servers and files from `/tmp`.
- The user runs builds and flashes. Give the build command, then stop.
