# Grok leg, issue 3607, Dec 10 2026 (cloud browser, Fast verified before and after)

1. ToS line: mostly correct, one soft edge. Hand-started notebook, manual GPU menu, Drive mount and sync are ordinary Colab use; rejecting auto-clickers, keep-alives and CAPTCHA workarounds is right. The Drive-resident clone plus Blender install plus stage sync stays human-initiated and on the safe side; the GCP failover is a separate path, not a Colab orchestrator. Residual risk is only session limits and the GPU allocation lottery. No redesign needed.

2. Speed factors: directionally usable, numerically soft; the weakest quantitative claim. Cycles is sensitive to OptiX vs CUDA backend, tile and adaptive sampling settings in the ship files, memory pressure (L4 24 GB vs 5080 16 GB can flip rankings), denoiser choice, and whether the bake is GPU-bound or mixed. The pilot must measure stage 5 alone on the same .blend, same Blender 4.5.14 build, same device flags and output settings. Until then the L4 and A100 hour and unit ranges are planning envelopes, not forecasts; unit burn rates are also moving targets post-October 2026.

3. Checkpointing: bounds loss for whole stages, not mid-stage-5. The result.txt plus skip-later-stages plus persistent job folder contract gives clean stage-level resume. Missing: stage 5 is monolithic (30 to 40 min on PC, potentially multi-hour in cloud); a disconnect inside it loses the whole bake. No progressive output, resume-from-sample, or external bake cache. Acceptable for a pilot; the first thing fleet runs will need answered (progressive render features, or splitting the paint bake into smaller independent jobs).

4. Cloud Godot verification: acceptable as the gate, not final truth. Matches CI precedent. Parity risks under-weighted: path separators and case sensitivity, font/FreeType differences if checks render text, device selection (OptiX vs CUDA) affecting GPU-side validation, floating point and denoise non-determinism making screenshot hashes diverge on a good bake. Final install and human visual check stay on the PC.

5. Order: Colab-first is correct; no better compliant burn path exists. The only compliant burn is human-started sessions repeated until units are gone or allocation fails too often; there is no supported background or scheduled Colab path. Spot L4 on GCP is the clean hand-off.

Overall: tight enough to pilot. The two places that will hurt first are the unmeasured Cycles speed factors and the lack of mid-stage-5 resume.
