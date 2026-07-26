# Fork roadmap (cv-main)

## Whose work this is

**MLXBits Image Studio was written by [plz12345](https://github.com/plz12345) and lives at
[MLXBits/image-studio](https://github.com/MLXBits/image-studio).** The app, its design, the
gallery, the queue, the warm persistent driver and the JobRunner engine that makes adding a
model family a matter of writing a spec are all his. This repository is a fork, and
everything described below is an addition on top of that foundation.

Bugs we find in his code go back to him rather than staying here. Work taken from other
people keeps their name on it: in our mflux build the original author stays the commit
author, and the README there lists every community pull request pulled in, with a link and
a name.

## What the fork is for

This file belongs to the **fork**. Upstream's plan lives in `ROADMAP.md`, which we have
never edited and never will, so the two never collide on a rebase.

The fork exists because we run our own mflux build, `mflux-cv`, which carries models and
options that published mflux does not. Everything here is additive: the app still runs on
published mflux, and a family whose CLI is missing is hidden rather than broken.

## The rule that shapes everything

**Capability is judged per install, per CLI, and per flag.** Never from a distribution
name: the install at `~/.local/bin` on the dev machine reports as `mflux` yet ships FIBO
and Qwen. `Utilities/MfluxBackend.swift` reads the install's own parser sources and
answers `accepts(flag:)` in about 19 ms.

This matters because of the failure mode. A flag the CLI does not know does not get
ignored, it kills the run at argparse, and on the warm path an unexpected keyword raises
before the model ever starts. Four separate bugs of that exact shape have been shipped and
fixed here. Any new option gets a probe before it gets a control.

## Shipped

Ordered by what depends on what, not by date.

### Backend

- **Install picker.** Choose which mflux an install runs against, see what that install
  can and cannot do, and get the model list filtered to match.
- **Dual-distribution installer.** Installs either `mflux` or `mflux-cv` into its own
  environment under Application Support. They ship identically named console scripts, so
  one shared bin directory would have them overwrite each other.
- **Warm driver, every path.** One resident model across runs, now including the edit and
  ControlNet variants, which are exactly the ones you iterate on hardest. FIBO's companion
  VLM stays resident too.

### Model families

- **Mage Flow** (Turbo / RL / Base) plus **Mage Flow Edit**, the multi-reference half.
  Fork-only: no `mflux-generate-mage-flow` exists upstream.
- **Qwen-Image** and **Qwen-Image Edit**, with an ordered reference list.
- **FIBO** and **FIBO Lite**, JSON-native, with a structured prompt editor that builds the
  schema field by field so runs stay warm instead of paying a VLM pass, plus
  *Inspire from image* and *Refine* assists.
- **FIBO Edit RMBG**: subject cut onto transparency with an optional raw matte, a
  localized mask, and an output-size control.

### Modifiers

- **Z-Image Union ControlNet**: up to four controls (canny, depth, mlsd, hed, pose) with
  per-control and global strength.
- **Krea 2 depth ControlNet**, which either estimates depth from a photo or takes a
  ready-made depth map verbatim.
- **Krea 2 Uncensor**, and its Euler sampler.
- **Memory escape hatches** across the heavy families: Low RAM and tiled VAE decode.

### Interface

- One drop target per image well, resolving both Finder drags and in-app gallery drags.
  Two stacked targets meant one source was always silently dead.
- One shared ordered reference list for the three edit families.
- Metadata panel showing what conditioned an image: control type and strength, and
  thumbnails of every input.

## What is fork-only, and what is not

Published mflux 0.18.0 already ships Qwen, FIBO, FIBO Edit and the two FIBO VLM CLIs, so
those families work on a stock install. Genuinely fork-only today:

| Needs `mflux-cv` | Why |
| --- | --- |
| Mage Flow, Mage Flow Edit | no such CLI upstream |
| Z-Image ControlNet, Krea 2 depth ControlNet | no such CLI upstream |
| Krea 2 | upstream has it on main, not in a release |
| Krea 2 Uncensor, `--max-size`, `--renormalization`, `--vae-tile-size` | fork-only flags |
| Z-Image sigma schedules, Ideogram CFG truncation | fork-only model parameters |

Everything in that table is gated. The families disappear from the picker, the flags are
probed before being sent, and the two model parameters are dropped with a note in the job
log when the backend has no such argument.

## Next

1. **ERNIE-Image-Turbo.** The same shape as Z-Image, and the smallest footprint of any
   candidate, which makes it the one that runs on a Mac that cannot hold the others.
   Upstream has it queued too, so this is a place to let him go first.
2. **A warm path for FIBO Edit's VLM structuring**, so the first plain-language edit
   instruction stops costing a separate load.
3. **ControlNet for Qwen and FIBO**, once the mflux side exists in our build.
4. **Follow published mflux.** Every release moves the fork-only column, and the app's
   probes already tell us where. Krea 2 is the next one to cross over.

## Contributing back

Fixes that belong to upstream's own code go upstream; our families stay here. Upstream is
`MLXBits/image-studio`, this fork tracks it, and anything we send goes as a small,
self-contained pull request rather than a wall of features.
